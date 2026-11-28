// Copyright 2026 100visionapps.
// Licensed under the Apache License, Version 2.0. See LICENSE.
//
// RenderEngine: owns GPU state and renders RenderTargets handed out by a ViewProvider.
// All mutation happens on the render thread; other threads talk to it through `inbox`
// (renderer-spec 2.5). v1 pipeline: scene pass (HDR gamma colour + glow distance + reverse-Z
// depth into the drawable), bloom pyramid (compute, per slice, physical texel space), then the
// composite pass into the drawable (renderer-spec 4.4 / 4.6 / 4.7).
//
// Debug switch: PLUME_BLOOM=0 in the environment turns bloom off for a process (view renders
// with and without bloom from the CLI).
//
// Matrix chain (renderer-spec 1.2), all shading in "TB room" space (Unity LH, decimetres):
//   worldFromTbRoom   = placement * S * Scale(0.1)          S = diag(1,1,-1)
//   clipFromTbRoom[i] = projection[i] * viewFromWorld[i] * worldFromTbRoom

import Foundation
import Metal
import QuartzCore
import simd
import BrushKit
import PlumeMath
import PlumeShaderTypes

private let log = PlumeLogger("render")

// MARK: - Inbox

public enum RenderCommand: @unchecked Sendable {
  /// Drop the current sketch and re-arm placement. Bounds are canvas-space decimetres.
  case resetSketch(boundsMin: SIMD3<Float>, boundsMax: SIMD3<Float>)
  /// Strokes in file order.
  case appendStrokes([PackedStroke])
  /// Post right after `appendStrokes`: the strokes still waiting to be added draw themselves in over `duration`
  /// seconds (nil: by how many there are) instead of streaming in as fast as the frame budget allows. The clock
  /// starts once the painting is placed in the room. See `SketchReveal`.
  case revealSketch(duration: Double?)
  /// Like `revealSketch`, but timed: the waiting strokes appear at these seconds after the start, in order (a
  /// letter's replay, `StudioKit.ReplaySchedule`). Replaces any reveal in progress.
  case revealSketchTimed([Double])
  case setImmersion(ImmersionMode)
  /// Bloom switch and strength (`RenderSettings.bloom`).
  case setBloom(BloomSettings)
  case setPlacement(SketchPlacement)
  /// Installs (or removes) the per-frame live stroke source (painting). Render-thread confined.
  case setLiveStrokeSource(LiveStrokeSource?)
  /// Undo / redo / hide strokes by key.
  case setStrokesVisible([UInt64], Bool)
  /// Sketch-clock position (milliseconds) at the moment of this command; post it right after
  /// `resetSketch` for a loaded sketch so particle animation lines up with the stored birth times.
  case setSketchClockOffset(milliseconds: UInt32)
  /// Music analysis source for the audio-reactive brushes (`RenderSettings.audio`).
  case setAudio(AudioReactivity)
  /// Scene light rig, ambient, fog and reflection (`RenderSettings.lighting`).
  case setLighting(SceneLighting)
  /// Freezes (or releases, nil) the shader clock, in seconds (`RenderSettings.timeOverride`).
  case setTimeOverride(Float?)
  /// Shows a Tilt Brush environment (sky, stage, props, dust, lights); nil removes it. See `EnvironmentRenderer`.
  case setEnvironment(EnvironmentSelection?)
  /// Installs (or removes) the hand palette's per-frame draw source (see `PaletteLayer`). Render-thread confined.
  case setPaletteSource(PaletteDrawSource?)
  /// Reference images to trace (UI/ReferenceImageLayer.swift): canvas-space quads drawn after the composite.
  case setReferenceImages([ReferenceImageSpec])
  /// Zoom, nest and auto zoom of the painting (`ZoomRuntime`).
  case zoom(ZoomCommand)
  /// The selected strokes, their live transform and box (SelectionRuntime.swift); `.none` clears it.
  case setSelection(SelectionSpec)
  /// Real objects hide paint behind them in mixed immersion (`RenderSettings.roomOcclusion`, RoomOcclusionPass).
  case setRoomOcclusion(Bool)
}

public final class RenderInbox: @unchecked Sendable {
  private let lock = NSLock()
  private var queue: [RenderCommand] = []

  public init() {}

  public func post(_ c: RenderCommand) {
    lock.lock(); queue.append(c); lock.unlock()
  }

  func drain() -> [RenderCommand] {
    lock.lock(); defer { lock.unlock() }
    let q = queue
    queue.removeAll(keepingCapacity: true)
    return q
  }
}

public struct EngineStats: Sendable {
  public var frames = 0
  public var strokes = 0
  public var vertices = 0
  public var indices = 0
  public var lastFrameMilliseconds: Double = 0
  public var placed = false
}

// MARK: - Engine

public final class RenderEngine: @unchecked Sendable {
  public let renderDevice: RenderDevice
  public let inbox = RenderInbox()

  /// Brush materials: one slot per descriptor (shader flags, parameters, texture paths).
  public let materialTable: BrushMaterialTable
  /// Brush textures, loaded lazily from the injected root (see `init(renderDevice:settings:textureRoot:catalog:)`).
  public let textureLibrary: TextureLibrary
  public let samplerCache: SamplerCache

  // Render-thread state.
  private var settings: RenderSettings
  private let store: GPUBatchStore
  private let pipelines: PipelineCache
  /// Sky, stage, props and dust of the chosen environment (nothing until `.setEnvironment`).
  let environment: EnvironmentRenderer
  /// nil when the bloom kernels cannot be built (logged once); the scene then draws without bloom.
  private let bloomPass: BloomPass?
  /// Halo depth for bloom over passthrough (RPL-08). Nil when its kernel is missing: halos are then clipped.
  private let glowHaloPass: GlowHaloPass?
  /// Stroke shadows on the real surfaces (ShadowPass.swift). Nil when its shaders are missing: no shadows then.
  private lazy var shadowPass: ShadowPass? = {
    do { return try ShadowPass(device: renderDevice.device, library: renderDevice.library) } catch {
      log.error("shadows off: \(String(describing: error))")
      return nil
    }
  }()
  /// Room-mesh occlusion over passthrough (RoomOcclusionPass.swift). Nil when its shader is missing: no occlusion then.
  private lazy var roomOcclusionPass: RoomOcclusionPass? = {
    do { return try RoomOcclusionPass(device: renderDevice.device, library: renderDevice.library) } catch {
      log.error("room occlusion off: \(String(describing: error))")
      return nil
    }
  }()
  /// Where the painting is in the room, for Pin to room (published every frame).
  public let placementProbe = PlacementProbe()
  /// Bound to the composite's bloom slots while bloom is off.
  private lazy var bloomBlack = BloomPass.makeBlackTexture(device: renderDevice.device)
  /// PLMaterialUniforms of every slot, 256 bytes apart (immutable after init).
  private let materialBuffer: MTLBuffer
  private struct SlotBinding {
    var main: (MTLTexture, MTLSamplerState)
    var bump: (MTLTexture, MTLSamplerState)
    var mask: (MTLTexture, MTLSamplerState)
    var extras: [(MTLTexture, MTLSamplerState)]
  }
  private var slotBindings: [MaterialSlotID: SlotBinding] = [:]
  /// Music analysis for the audio-reactive brushes; nil = silence (AUDIO_REACTIVE off).
  private var audioFeed: AudioFeed?
  /// `_WaveFormTex` / `_FFTTex`, three copies so the CPU never rewrites a texture the GPU still reads.
  private let waveformTextures: [MTLTexture]
  private let fftTextures: [MTLTexture]
  private let audioSampler: MTLSamplerState
  private var pendingStrokes: [PackedStroke] = []
  private var pendingIndex = 0
  /// Keys hidden (`setStrokesVisible(..., false)`) while their strokes still waited in `pendingStrokes`: applied as
  /// each one reaches the store, so an undo, erase or shared change right after a load or append is not lost.
  private var pendingHidden = Set<UInt64>()
  /// A loaded sketch drawing itself in (`RenderCommand.revealSketch`); nil when strokes stream in at full speed.
  private var reveal: SketchReveal?
  /// Builds brush pipelines and textures ahead of their first use (BrushPrewarm.swift).
  let prewarmer: BrushPrewarmer
  private var prewarmFormatsNoted = false
  private var sketchBounds: (min: SIMD3<Float>, max: SIMD3<Float>)?
  private var worldFromTbRoom = matrix_identity_float4x4
  /// Zoom and nesting of the painting. `status` and `onNestChanged` are for the UI; the rest is render-thread only.
  public let zoom = ZoomRuntime()
  /// Box around everything committed (canvas space): the sphere that picks the nest levels worth drawing.
  private var contentBounds: (min: SIMD3<Float>, max: SIMD3<Float>)?
  private var lastZoomTime: Double?
  private var zoomStrokeActive = false
  private var zoomGrabbing = false
  private var placed = false
  /// Where the floor is (plane detection, else an eye-height estimate): an environment's room stands on it.
  private var floor = EnvironmentFloor()
  /// The floor height the room was last placed at (0 when no environment was shown).
  private var appliedFloorY: Float = 0
  private var lastEyePose: simd_float4x4?
  private var frameCounter = 0
  private var startTime = CACurrentMediaTime()
  /// Sketch-clock seconds at `startTime`: strokes loaded from a file carry sketch-second birth times,
  /// so animated brushes need `time` on the same base (`LoadedSketch.nextTimestampMs`).
  private var sketchClockOffsetSeconds: Float = 0
  private var loggedFirstFrame = false
  private var liveSource: LiveStrokeSource?
  /// The hand palette: quads drawn after the composite (PaletteLayer.swift). Lazy so the engine's init is untouched.
  private lazy var palette = PaletteLayer(renderDevice: renderDevice)
  /// The selection: its strokes drawn again with its transform and tint, and its box (SelectionRuntime.swift).
  private lazy var selection = SelectionRuntime(device: renderDevice.device, slots: Self.slotCount, levels: Self.maxNestLevels)
  /// Reference images: canvas-space quads drawn after the composite, before the palette (ReferenceImageLayer.swift).
  private lazy var referenceImages = ReferenceImageLayer(renderDevice: renderDevice)
  private let liveRing: LiveStrokeRing
  private var frameLiveItems: [DrawItem] = []
  /// The audio analysis the textures of this engine frame were written from.
  private var frameAudio: AudioFrame?
  private var lastHeadPose: simd_float4x4?
  /// Keys for strokes appended from a loaded sketch (painted strokes use small keys).
  private var nextLoadedKey: UInt64 = 1 << 40

  // Per-frame uniform ring (3 frames in flight x up to 2 targets per frame).
  private static let slotSize = 32 * 1024
  private static let slotCount = 6
  /// Per-level blocks (zoom and nest) follow the frame, view, canvas and composite uniforms of a slot: the frame
  /// uniforms (512 bytes) then the canvas uniforms (256) of each level drawn.
  private static let levelBase = 2048
  private static let levelStride = 768
  /// Most levels one frame can draw (the blocks that fit a slot), and the vertices all levels together may cost.
  private static let maxNestLevels = (slotSize - levelBase) / levelStride
  private static let nestVertexBudget = 8_000_000
  private let ring: MTLBuffer
  private let inFlight = DispatchSemaphore(value: 3)

  private var transient: (key: TransientKey, hdr: MTLTexture, glow: MTLTexture)?
  /// Tests: make the intermediate targets CPU-readable. The HDR scene colour of the last frame.
  public var debugShareTransients = false {
    didSet { bloomPass?.debugShare = debugShareTransients }
  }
  /// Tests and winding checks: draws every pass with this cull mode instead of the shader's own.
  public var debugCullOverride: PassCull?
  /// Tests: runs on the command buffer right after the scene passes, before bloom and the
  /// composite, with the HDR target (all slices). Lets a test put exact values into the scene.
  public var debugAfterScene: ((MTLCommandBuffer, MTLTexture) -> Void)?
  /// Tests: called when a frame's command buffer has completed (GPU times, errors).
  public var debugFrameCompleted: ((MTLCommandBuffer) -> Void)?
  public var debugHDR: MTLTexture? { transient?.hdr }
  /// Brush pipelines built so far (tests: a warmed brush must not add one when it is first drawn).
  var debugBrushPipelineCount: Int { pipelines.brushPipelineCount }
  func debugHasBrushPipeline(_ key: PipelineCache.BrushKey) -> Bool { pipelines.hasBrushPipeline(key) }
  func debugBuildBrushPipeline(_ key: PipelineCache.BrushKey) throws -> MTLRenderPipelineState { try pipelines.brushPipeline(key) }
  private struct TransientKey: Equatable { var w: Int, h: Int, slices: Int }

  private let statsLock = NSLock()
  private var _stats = EngineStats()
  public var stats: EngineStats { statsLock.lock(); defer { statsLock.unlock() }; return _stats }

  /// - Parameters:
  ///   - textureRoot: folder that brush texture paths are relative to (descriptor paths look like
  ///     "Marker-<guid>/MainTex.png"). The app passes `Bundle.main.resourceURL?.appendingPathComponent("Brushes")`;
  ///     the CLI the repo's `Resources/Brushes`. nil falls back to `renderDevice.textureRoot`, then to
  ///     `TextureLibrary.defaultRoot()`. A missing folder or file never breaks drawing: textures
  ///     become 1x1 white and one line is logged per texture.
  ///   - catalog: brush catalog for the material table (default: the bundled `brushes.json`).
  public init(renderDevice: RenderDevice, settings: RenderSettings = RenderSettings(),
              textureRoot: URL? = nil, catalog: BrushCatalog? = nil) {
    self.renderDevice = renderDevice
    self.settings = settings
    let brushCatalog: BrushCatalog
    if let catalog { brushCatalog = catalog } else if let bundled = try? BrushCatalog.bundled() {
      brushCatalog = bundled
    } else {
      log.error("brush catalog unavailable; every brush uses the fallback material")
      brushCatalog = BrushCatalog(brushes: [])
    }
    let materials = BrushMaterialTable(catalog: brushCatalog)
    self.materialTable = materials
    self.materialBuffer = materials.makeUniformBuffer(device: renderDevice.device)
    let root = textureRoot ?? renderDevice.textureRoot ?? TextureLibrary.defaultRoot()
    let textures = TextureLibrary(device: renderDevice.device, root: root)
    self.textureLibrary = textures
    self.samplerCache = SamplerCache(device: renderDevice.device)
    self.store = GPUBatchStore(device: renderDevice.device, materials: materials)
    // Particle shaders read the material block in the vertex stage too (drift, fall, curl).
    let pipelineCache = PipelineCache(renderDevice, vertexMaterial: true)
    self.pipelines = pipelineCache
    self.prewarmer = BrushPrewarmer(catalog: brushCatalog, table: materials, pipelines: pipelineCache, textures: textures)
    self.environment = EnvironmentRenderer(renderDevice: renderDevice, brushTextureRoot: root)
    do {
      self.bloomPass = try BloomPass(renderDevice: renderDevice)
    } catch {
      log.error("bloom unavailable: \(error)")
      self.bloomPass = nil
    }
    self.glowHaloPass = try? GlowHaloPass(renderDevice: renderDevice)
    if ProcessInfo.processInfo.environment["PLUME_BLOOM"] == "0" { self.settings.bloom.enabled = false }
    self.liveRing = LiveStrokeRing(device: renderDevice.device)
    func audioTexture(_ width: Int, _ label: String) -> MTLTexture {
      let d = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .rgba32Float, width: width, height: 1, mipmapped: false)
      d.usage = .shaderRead
      d.storageMode = .shared
      let t = renderDevice.device.makeTexture(descriptor: d)!
      t.label = label
      return t
    }
    self.waveformTextures = (0 ..< 3).map { audioTexture(AudioFrame.waveformWidth, "Plume.audio.waveform\($0)") }
    self.fftTextures = (0 ..< 3).map { audioTexture(AudioFrame.fftWidth, "Plume.audio.fft\($0)") }
    let sd = MTLSamplerDescriptor()
    sd.minFilter = .linear
    sd.magFilter = .linear
    sd.sAddressMode = .repeat   // Unity's default wrap mode: the shaders index `uv.x * 0.2 + 0.025 * worldPos.y`, which leaves 0..1
    sd.tAddressMode = .repeat
    self.audioSampler = renderDevice.device.makeSamplerState(descriptor: sd)!
    self.audioFeed = Self.feed(for: self.settings.audio)
    self.ring = renderDevice.device.makeBuffer(length: Self.slotSize * Self.slotCount, options: .storageModeShared)!
    ring.label = "Plume.UniformRing"
    log.info("engine ready: device=\(renderDevice.device.name) libraryFromSource=\(renderDevice.libraryFromSource) materials=\(materials.slots.count) textureRoot=\(root?.path ?? "none")")
  }

  private static func feed(for audio: AudioReactivity) -> AudioFeed? {
    switch audio {
    case .off: return nil
    case .synthetic(let bpm): return SyntheticAudioFeed(bpm: bpm)
    case .custom(let f): return f
    }
  }

  /// Starts loading the textures of these brushes on a background queue, so the first stroke of a
  /// brush does not hitch the render thread. Call when a brush is selected or a picker is shown.
  /// Thread-safe.
  public func prefetchTextures(forBrushes guids: [UUID]) {
    let ids = Set(guids.compactMap { materialTable.slotID(for: $0) })
    textureLibrary.prefetch(paths: materialTable.texturePaths(for: ids))
  }

  // MARK: Loop

  /// Runs until the provider is invalidated or `isCancelled` returns true. Call on the render
  /// thread (never the main actor).
  public func run(on provider: ViewProvider, isCancelled: @escaping () -> Bool = { false }) {
    log.info("render loop starting")
    var lastState: ProviderState?
    while !isCancelled() {
      let state = provider.state
      if state != lastState {
        log.info("provider state: \(String(describing: state))")   // paused until the headset is worn
        lastState = state
      }
      switch state {
      case .invalidated:
        log.info("render loop ended: provider invalidated")
        return
      case .paused:
        provider.waitUntilRunning()
      case .running:
        autoreleasepool { renderOneFrame(provider) }
      }
    }
  }

  /// Starts the render loop on its own high-priority thread (never the main actor, ADR/CONTEXT
  /// "Concurrency"). The thread exits when the provider is invalidated.
  @discardableResult
  public func startThread(provider: ViewProvider, onFinish: (@Sendable () -> Void)? = nil) -> Thread {
    nonisolated(unsafe) let provider = provider
    let thread = Thread { [self] in
      run(on: provider)
      onFinish?()
    }
    thread.name = "Plume.RenderThread"
    thread.qualityOfService = .userInteractive
    thread.start()
    return thread
  }

  /// Renders one frame (tests, goldens, CLI).
  public func renderOnce(on provider: ViewProvider) {
    autoreleasepool { renderOneFrame(provider) }
  }

  private func renderOneFrame(_ provider: ViewProvider) {
    guard let frame = provider.nextFrame() else { return }
    let t0 = CACurrentMediaTime()
    frame.beginUpdate()
    drainInbox()
    frame.endUpdate()
    frame.waitUntilOptimalInput()

    // Auto zoom and level renumbering first, so the hands below see the canvas as it is drawn this frame.
    let zoomNow = CACurrentMediaTime()
    zoom.advance(dt: lastZoomTime.map { zoomNow - $0 } ?? 0, strokeActive: zoomStrokeActive, grabbing: zoomGrabbing)
    lastZoomTime = zoomNow

    // Live strokes (hands -> brush geometry) right after the optimal-input wait, so the brush
    // tip uses the freshest hand pose (renderer-spec 4.2 step 5). The hands reach the canvas through the zoom:
    // `tbRoomFromWorld` here is canvas-from-world (placement and zoom), so a stroke is stored at the scale it is seen.
    var live = LiveFrameOutput()
    if let src = liveSource {
      let worldFromCanvas = worldFromTbRoom * zoom.view.matrix
      let ctx = LiveFrameContext(time: frame.trackableAnchorTime, frameIndex: frameCounter,
                                 headPose: lastHeadPose, tbRoomFromWorld: worldFromCanvas.inverse,
                                 worldFromTbRoom: worldFromCanvas, placed: placed)
      live = src.updateLiveStrokes(ctx)
      for c in live.commits { store.append(c); extendContent(c.boundsMin, c.boundsMax) }
      zoomStrokeActive = live.strokeActive
      zoomGrabbing = live.grabbing
      if let grab = live.worldGrabDelta {
        // The hands moved the painting by `grab` in world space; in room space that is P^-1 * grab * P.
        let m = worldFromTbRoom.inverse * grab.matrix * worldFromTbRoom
        zoom.applyGrab(Sim3(TrTransform(matrix: m)), strokeActive: live.strokeActive)
      }
    }

    placementProbe.publish(worldFromTbRoom: worldFromTbRoom, zoomView: zoom.view.matrix, placed: placed,
                           grabbing: zoomGrabbing)
    let targets = frame.beginSubmission()
    guard !targets.isEmpty else { frame.endSubmission(); return }

    inFlight.wait()
    // The GPU is done with this slot's live buffers only after the semaphore.
    if let box = selection.boxMesh(worldFromCanvas: worldFromTbRoom * zoom.view.matrix) { live.meshes.append(box) }
    frameLiveItems = liveRing.write(live.meshes, slot: frameCounter % 3, materials: materialTable)
    palette.beginFrame(slot: frameCounter % 3)
    referenceImages.beginFrame(slot: frameCounter % 3, worldFromCanvas: worldFromTbRoom * zoom.view.matrix,
                               live: (liveSource as? ReferenceImageLiveSource)?.referenceImageLiveState())
    guard let cb = renderDevice.queue.makeCommandBuffer() else {
      inFlight.signal()
      frame.endSubmission()
      return
    }
    cb.label = "Plume.Frame\(frameCounter)"
    for (i, t) in targets.enumerated() { encode(t, targetIndex: i, into: cb) }
    cb.addCompletedHandler { [inFlight, weak self] done in
      self?.debugFrameCompleted?(done)
      inFlight.signal()
    }
    cb.commit()
    frame.endSubmission()

    frameCounter += 1
    if frameCounter == 1 || frameCounter % 900 == 0 {
      log.info("frame \(frameCounter): strokes=\(store.strokeCount) placed=\(placed) head=\(lastHeadPose != nil) live=\(frameLiveItems.count)")
    }
    let ms = (CACurrentMediaTime() - t0) * 1000
    statsLock.lock()
    _stats.frames = frameCounter
    _stats.strokes = store.strokeCount
    _stats.vertices = store.vertexCount
    _stats.indices = store.indexCount
    _stats.lastFrameMilliseconds = ms
    _stats.placed = placed
    statsLock.unlock()
  }

  // MARK: Prewarm

  /// Compiles the shaders and decodes the textures of `brushes` on a background queue before they are first drawn, in
  /// this order (the brush in hand first). `urgent` puts them ahead of what is still waiting. Safe from any thread;
  /// starts with the first rendered frame, which is when the output's formats are known.
  public func prewarm(brushes: [UUID], urgent: Bool = false) {
    prewarmer.request(brushes, urgent: urgent)
  }

  // MARK: Inbox

  private func drainInbox() {
    for c in inbox.drain() {
      switch c {
      case .resetSketch(let lo, let hi):
        store.removeAll()
        selection.apply(.none, store: store)
        pendingStrokes.removeAll()
        pendingIndex = 0
        pendingHidden.removeAll()
        reveal = nil
        sketchBounds = (lo, hi)
        contentBounds = lo == hi ? nil : (lo, hi)
        zoom.handle(.clearAll, zoomContext())
        placed = false
        startTime = CACurrentMediaTime()
        sketchClockOffsetSeconds = 0
        log.info("sketch reset; bounds \(lo.x),\(lo.y),\(lo.z) .. \(hi.x),\(hi.y),\(hi.z)")
      case .appendStrokes(let s):
        pendingStrokes.append(contentsOf: s)
        for stroke in s { extendContent(stroke.boundsMin, stroke.boundsMax) }
        // Decode the textures this sketch needs off the render thread while strokes stream in.
        let ids = Set(s.map { materialTable.resolve(brush: $0.brush, fallback: $0.blend) })
        textureLibrary.prefetch(paths: materialTable.texturePaths(for: ids))
      case .revealSketch(let duration):
        let waiting = pendingStrokes.count - pendingIndex
        reveal = waiting > 0 ? SketchReveal(total: waiting, base: pendingIndex, duration: duration) : nil
      case .revealSketchTimed(let times):
        let waiting = pendingStrokes.count - pendingIndex
        reveal = waiting > 0 ? SketchReveal(times: times, total: waiting, base: pendingIndex) : nil
      case .setImmersion(let m):
        settings.immersion = m
      case .setBloom(let b):
        settings.bloom = b
      case .setPlacement(let p):
        settings.placement = p
        placed = false
      case .setLiveStrokeSource(let src):
        liveSource = src
      case .setPaletteSource(let src):
        palette.source = src
      case .setReferenceImages(let specs):
        referenceImages.specs = specs
      case .setStrokesVisible(let keys, let visible):
        store.setVisible(keys, visible)
        if pendingIndex < pendingStrokes.count {
          if visible { pendingHidden.subtract(keys) } else { pendingHidden.formUnion(keys) }
        }
      case .setSketchClockOffset(let ms):
        sketchClockOffsetSeconds = Float(ms) / 1000
        startTime = CACurrentMediaTime()
      case .setAudio(let a):
        settings.audio = a
        audioFeed = Self.feed(for: a)
      case .setLighting(let l):
        settings.lighting = l
      case .setTimeOverride(let t):
        settings.timeOverride = t
      case .setEnvironment(let selection):
        environment.select(selection, now: CACurrentMediaTime())
      case .setRoomOcclusion(let on):
        settings.roomOcclusion = on
      case .zoom(let command):
        zoom.handle(command, zoomContext())
      case .setSelection(let spec):
        selection.apply(spec, store: store)
      }
    }
    // Budgeted append (renderer-spec 2.5: 1.5 ms per frame) so a big sketch streams in.
    let deadline = CACurrentMediaTime() + 0.0015
    // A sketch drawing itself in adds only as many strokes as the reveal has reached; it waits for the room to be
    // placed before its clock starts, so none of it plays while the headset is still finding the floor.
    var limit = pendingStrokes.count
    if var r = reveal {
      if placed {
        let target = r.target(now: CACurrentMediaTime())
        limit = min(limit, r.base + target)
        reveal = r.isComplete(target) ? nil : r
      } else {
        limit = min(limit, r.base)
      }
    }
    while pendingIndex < limit, CACurrentMediaTime() < deadline {
      var s = pendingStrokes[pendingIndex]
      if s.key == 0 { s.key = nextLoadedKey; nextLoadedKey += 1 }
      store.append(s)
      if pendingHidden.contains(s.key) { store.setVisible([s.key], false) }
      pendingIndex += 1
    }
    if pendingIndex >= pendingStrokes.count, pendingIndex > 0 {
      pendingStrokes.removeAll(keepingCapacity: false)
      pendingIndex = 0
      pendingHidden.removeAll()
    }
  }

  // MARK: Zoom

  private func extendContent(_ lo: SIMD3<Float>, _ hi: SIMD3<Float>) {
    guard lo.x.isFinite, hi.x.isFinite, lo.y.isFinite, hi.y.isFinite, lo.z.isFinite, hi.z.isFinite else { return }
    if let b = contentBounds { contentBounds = (simd_min(b.min, lo), simd_max(b.max, hi)) } else { contentBounds = (lo, hi) }
  }

  /// A sphere around the committed strokes in canvas space.
  private var contentSphere: (center: SIMD3<Double>, radius: Double)? {
    guard let b = contentBounds else { return nil }
    let c = (b.min + b.max) * 0.5
    return (SIMD3<Double>(Double(c.x), Double(c.y), Double(c.z)), max(Double(simd_length(b.max - b.min)) * 0.5, 0.05))
  }

  private func zoomContext() -> ZoomRuntime.Context {
    ZoomRuntime.Context(content: contentSphere, headPose: lastHeadPose, tbRoomFromWorld: worldFromTbRoom.inverse)
  }

  /// The levels of the nest to draw this frame (outermost first) and where their uniform blocks are.
  private struct LevelPlan {
    var levels: [Int] = [0]
    var zeroBlock = 0
    var allBlocks: [Int] { Array(levels.indices) }
  }

  private func levelPlan(clipFromRoom: [simd_float4x4], eyeRoom: SIMD3<Float>, view0: RenderView?) -> LevelPlan {
    guard let nest = zoom.nest, let content = contentSphere, store.strokeCount > 0, let v = view0 else { return LevelPlan() }
    let focal = Double(v.projection.columns.1.y) * v.viewport.height * 0.5
    var levels = NestLevels.select(
      nest: nest, view: zoom.view, contentCenter: content.center, contentRadius: content.radius,
      eye: SIMD3<Double>(Double(eyeRoom.x), Double(eyeRoom.y), Double(eyeRoom.z)), focalPixels: focal,
      maxOuter: 3, maxLevels: Self.maxNestLevels, costPerLevel: max(store.vertexCount, 1), budget: Self.nestVertexBudget)
    levels = levels.filter { level in
      if level == 0 { return true }
      let l = zoom.view * nest.level(level)
      let c = l.apply(content.center)
      let center = SIMD3<Float>(Float(c.x), Float(c.y), Float(c.z))
      let radius = Float(l.scale * content.radius)
      return clipFromRoom.contains { FrustumTest.sphereVisible(clipFromRoom: $0, center: center, radius: radius) }
    }
    return LevelPlan(levels: levels, zeroBlock: levels.firstIndex(of: 0) ?? 0)
  }

  /// The rotation of a similarity as a 4x4 (the normal matrix of a uniformly scaled canvas).
  private static func rotationMatrix(_ s: Sim3) -> simd_float4x4 {
    let r = simd_double3x3(s.rotation)
    func col(_ c: SIMD3<Double>, _ w: Float) -> SIMD4<Float> { SIMD4(Float(c.x), Float(c.y), Float(c.z), w) }
    return simd_float4x4(columns: (col(r.columns.0, 0), col(r.columns.1, 0), col(r.columns.2, 0), SIMD4(0, 0, 0, 1)))
  }

  // MARK: Placement

  /// True for the placements that put the environment's room origin at a chosen spot (not the sketch fit).
  private var environmentRoomPlacement: Bool {
    switch settings.placement {
    case .worldOrigin, .roomInFrontOfUser: return true
    default: return false
    }
  }

  /// Returns false while waiting for a head pose.
  private func resolvePlacement(headPose: simd_float4x4?) -> Bool {
    if placed { return true }
    switch settings.placement {
    case .worldOrigin:
      // Over an environment the room origin is on the floor: the world origin dropped to it.
      appliedFloorY = environment.isActive ? floor.y : 0
      worldFromTbRoom = Self.translation(SIMD3(0, appliedFloorY, 0)) * AxisConvention.unityToRealityKit * Self.scale(0.1)
      placed = true
      return true
    case .roomInFrontOfUser(let propDistance):
      guard let head = headPose ?? lastEyePose ?? (frameCounter > 180 ? Self.translation(SIMD3(0, 1.5, 0)) : nil) else { return false }
      appliedFloorY = floor.y
      worldFromTbRoom = SketchPlacement.worldFromRoomInFrontOfUser(head: head, propDistance: propDistance, floorY: floor.y)
      placed = true
      return true
    case .fixed(let m):
      worldFromTbRoom = m
      placed = true
      return true
    case .frontOfUser(let distance, let maxSize, let yawDegrees):
      guard let b = sketchBounds else { return true }   // nothing to place yet; identity is fine
      let head = headPose ?? (frameCounter > 180 ? Self.translation(SIMD3(0, 1.5, 0)) : nil)
      guard let head else { return false }
      let headPos = SIMD3<Float>(head.columns.3.x, head.columns.3.y, head.columns.3.z)
      var fwd = -SIMD3<Float>(head.columns.2.x, head.columns.2.y, head.columns.2.z)
      fwd.y = 0
      fwd = simd_length(fwd) < 1e-3 ? SIMD3(0, 0, -1) : simd_normalize(fwd)

      let ext = b.max - b.min
      let maxDimMeters = max(max(ext.x, ext.y), max(ext.z, 1e-3)) * 0.1
      let s = min(1, maxSize / maxDimMeters)
      let centerTb = (b.min + b.max) * 0.5
      let centerWorld = headPos + fwd * distance + SIMD3(0, -0.1, 0)

      let yaw = simd_float4x4(simd_quatf(angle: yawDegrees * .pi / 180, axis: SIMD3(0, 1, 0)))
      worldFromTbRoom = Self.translation(centerWorld) * yaw * AxisConvention.unityToRealityKit
        * Self.scale(0.1 * s) * Self.translation(-centerTb)
      placed = true
      log.info("placed sketch: scale \(s) center(world) \(centerWorld.x),\(centerWorld.y),\(centerWorld.z)")
      return true
    }
  }

  // MARK: Encode

  private func transientTargets(width: Int, height: Int, slices: Int) -> (hdr: MTLTexture, glow: MTLTexture) {
    let key = TransientKey(w: width, h: height, slices: slices)
    if let t = transient, t.key == key { return (t.hdr, t.glow) }
    func make(_ f: MTLPixelFormat, _ label: String) -> MTLTexture {
      let d = MTLTextureDescriptor()
      d.textureType = .type2DArray
      d.pixelFormat = f
      d.width = width
      d.height = height
      d.arrayLength = slices
      d.usage = [.renderTarget, .shaderRead]
      d.storageMode = debugShareTransients ? .shared : .private
      let t = renderDevice.device.makeTexture(descriptor: d)!
      t.label = label
      return t
    }
    let hdr = make(SceneFormats.hdr, "Plume.hdr")
    let glow = make(SceneFormats.glow, "Plume.glowDist")
    transient = (key, hdr, glow)
    return (hdr, glow)
  }

  private func encode(_ t: RenderTarget, targetIndex: Int, into cb: MTLCommandBuffer) {
    if let head = t.originFromDevice { lastHeadPose = head }
    floor.observe(measured: t.floorY, eyeY: EnvironmentFloor.meanEyeY(t.views))
    lastEyePose = EnvironmentFloor.centerEyePose(t.views)
    // An environment's room stands on the floor: re-place it when the floor estimate moves or an
    // environment appears, but only while nothing is painted (strokes must not slide).
    if placed, store.strokeCount == 0, environmentRoomPlacement,
       abs((environment.isActive ? floor.y : 0) - appliedFloorY) > 0.03 {
      placed = false
    }
    guard resolvePlacement(headPose: t.originFromDevice) else {
      // Waiting for tracking: show an empty frame so the compositor keeps running.
      encodeClearOnly(t, into: cb)
      return
    }
    let viewCount = t.views.count
    let layered = t.layout == .layered
    let amplified = layered && viewCount > 1
    if !prewarmFormatsNoted {
      prewarmFormatsNoted = true
      prewarmer.noteFormats(PrewarmFormats(amplified: amplified, viewCount: viewCount, depthFormat: t.depthFormat))
    }
    let (hdr, glow) = transientTargets(width: t.width, height: t.height, slices: viewCount)

    // ---- Uniforms ------------------------------------------------------------------------
    let slot = ((frameCounter % 3) * 2 + targetIndex) % Self.slotCount
    let base = slot * Self.slotSize
    let frameOff = base
    let viewOff = base + 512
    let canvasOff = base + 1024
    let compOff = base + 1280
    let raw = ring.contents()

    let tbRoomFromWorld = worldFromTbRoom.inverse
    var fu = PLFrameUniforms()
    let secs = settings.timeOverride ?? (sketchClockOffsetSeconds + Float(CACurrentMediaTime() - startTime))
    fu.time = SIMD4(secs / 20, secs, secs * 2, secs * 3)
    fu.xf_CS = matrix_identity_float4x4
    fu.xf_I_CS = matrix_identity_float4x4
    // While an environment is shown it owns the light rig (its lights, ambient and fog fade with it).
    if let envLighting = environment.advance(now: CACurrentMediaTime(), immersion: settings.immersion) {
      settings.lighting = envLighting
    }
    let lighting = settings.lighting
    fu.light0Dir = SIMD4(simd_normalize(SIMD3<Float>(lighting.light0Dir.x, lighting.light0Dir.y, lighting.light0Dir.z)), 0)
    fu.light0Color = lighting.light0Color
    fu.light1Dir = SIMD4(simd_normalize(SIMD3<Float>(lighting.light1Dir.x, lighting.light1Dir.y, lighting.light1Dir.z)), 0)
    fu.light1Color = lighting.light1Color
    fu.ambientColor = lighting.ambientColor
    fu.fogColor = lighting.fogColor
    fu.fogParams = lighting.fogParams
    fu.reflection = lighting.reflection
    // Audio analysis: one frame per engine frame (both eyes' targets share it).
    let audioSlot = frameCounter % 3
    let audio = audioFeed?.frame(at: Double(secs))
    if targetIndex == 0 || frameAudio == nil {
      let a = audio ?? .silence
      a.waveform.withUnsafeBytes {
        waveformTextures[audioSlot].replace(region: MTLRegionMake2D(0, 0, AudioFrame.waveformWidth, 1), mipmapLevel: 0,
                                            withBytes: $0.baseAddress!, bytesPerRow: AudioFrame.waveformWidth * 16)
      }
      a.fft.withUnsafeBytes {
        fftTextures[audioSlot].replace(region: MTLRegionMake2D(0, 0, AudioFrame.fftWidth, 1), mipmapLevel: 0,
                                       withBytes: $0.baseAddress!, bytesPerRow: AudioFrame.fftWidth * 16)
      }
      frameAudio = a
    }
    if let a = audio {
      fu.beatOutput = a.beatOutput
      fu.beatOutputAccum = a.beatOutputAccum
      fu.audioVolume = a.audioVolume
      fu.peakBandLevels = a.peakBandLevels
      fu.audioFlags = SIMD4(1, a.beatPhase, 0, 0)
    }
    (raw + frameOff).storeBytes(of: fu, as: PLFrameUniforms.self)

    var cu = PLCompositeUniforms()
    let bloomLerp = bloomPass == nil ? 0 : settings.bloom.lerpFactor(for: settings.immersion)
    cu.bloomWeights = BloomPass.compositeWeights
    cu.bloomIntensity = bloomLerp
    cu.glowAlphaGain = settings.glowAlphaGain
    cu.glowAlphaMax = settings.glowAlphaMax
    cu.glowCoreThreshold = 0.02
    cu.immersionMode = settings.immersion == .full ? 1 : 0
    cu.glowAlphaMode = settings.immersion == .full ? 0 : 2
    cu.glowDepthMode = settings.immersion == .full ? 0 : 1
    cu.envOpacity = 1

    // Billboards face the *centre* eye, so both eyes see the same orientation (renderer-spec 02 4.1 J).
    let eyeViews = Array(t.views.prefix(2))
    func tbPoint(_ w: SIMD3<Float>) -> SIMD3<Float> { let p = tbRoomFromWorld * SIMD4(w, 1); return SIMD3(p.x, p.y, p.z) }
    func tbVector(_ w: SIMD3<Float>) -> SIMD3<Float> { let p = tbRoomFromWorld * SIMD4(w, 0); return SIMD3(p.x, p.y, p.z) }
    let centerEyeTb = eyeViews.map { tbPoint($0.eyeWorld) }.reduce(SIMD3<Float>.zero, +) / Float(max(eyeViews.count, 1))
    var centerUpTb = eyeViews.map { v -> SIMD3<Float> in
      let c = v.viewFromWorld.inverse.columns.1
      return tbVector(SIMD3(c.x, c.y, c.z))
    }.reduce(SIMD3<Float>.zero, +)
    centerUpTb = simd_length(centerUpTb) > 1e-6 ? simd_normalize(centerUpTb) : SIMD3(0, 1, 0)

    var clipFromRoomViews: [simd_float4x4] = []
    for (i, v) in t.views.prefix(2).enumerated() {
      var vu = PLViewUniforms()
      let clipFromWorld = v.projection * v.viewFromWorld
      vu.clipFromWorld = clipFromWorld
      vu.clipFromTbRoom = clipFromWorld * worldFromTbRoom
      clipFromRoomViews.append(vu.clipFromTbRoom)
      let eyeTb = tbRoomFromWorld * SIMD4(v.eyeWorld, 1)
      vu.eyePosTbRoom = SIMD4(eyeTb.x, eyeTb.y, eyeTb.z, 1)
      vu.centerEyePosTbRoom = SIMD4(centerEyeTb, 1)
      vu.centerEyeUpTbRoom = SIMD4(centerUpTb, 0)
      let fwdWorld = -SIMD4<Float>(v.viewFromWorld.inverse.columns.2.x, v.viewFromWorld.inverse.columns.2.y,
                                   v.viewFromWorld.inverse.columns.2.z, 0)
      vu.eyeForwardTbRoom = tbRoomFromWorld * fwdWorld
      let p22 = v.projection.columns.2.z, p32 = v.projection.columns.3.z
      vu.depthParams = SIMD4(0, 0, p22, p32)
      vu.viewport = SIMD4(Float(v.viewport.originX), Float(v.viewport.originY),
                          Float(v.viewport.width), Float(v.viewport.height))
      (raw + viewOff + i * 256).storeBytes(of: vu, as: PLViewUniforms.self)
      withUnsafeMutablePointer(to: &cu.projZ) { p in
        p.withMemoryRebound(to: SIMD4<Float>.self, capacity: 2) { $0[i] = SIMD4(p22, p32, 0, 0) }
      }
    }
    (raw + compOff).storeBytes(of: cu, as: PLCompositeUniforms.self)

    var canvas = PLCanvasUniforms()
    canvas.tbRoomFromCanvas = matrix_identity_float4x4
    canvas.canvasFromTbRoom = matrix_identity_float4x4
    canvas.normalTbRoomFromCanvas = matrix_identity_float4x4
    canvas.params = SIMD4(1, 0, 0, 1)
    (raw + canvasOff).storeBytes(of: canvas, as: PLCanvasUniforms.self)

    // Zoom and nest: the painting is drawn once per visible level through `view * N^i`. Each level gets its own frame
    // uniforms (xf_CS: the scene-from-canvas the brush shaders scale by) and canvas uniforms (tbRoomFromCanvas).
    let plan = levelPlan(clipFromRoom: clipFromRoomViews, eyeRoom: centerEyeTb, view0: t.views.first)
    for (k, level) in plan.levels.enumerated() {
      let l = zoom.view * (zoom.nest?.level(level) ?? .identity)
      let lm = l.matrix
      var f = fu
      f.xf_CS = lm
      f.xf_I_CS = lm.inverse
      var c = PLCanvasUniforms()
      c.tbRoomFromCanvas = lm
      c.canvasFromTbRoom = lm.inverse
      c.normalTbRoomFromCanvas = Self.rotationMatrix(l)
      c.params = SIMD4(1, 0, 0, 1)
      (raw + base + Self.levelBase + k * Self.levelStride).storeBytes(of: f, as: PLFrameUniforms.self)
      (raw + base + Self.levelBase + k * Self.levelStride + 512).storeBytes(of: c, as: PLCanvasUniforms.self)
    }
    zoom.publish(levels: plan.levels.count, grabbing: zoomGrabbing)
    selection.writeBlocks(ring: raw, levelBase: base + Self.levelBase, levelStride: Self.levelStride,
                          levelCount: plan.levels.count, slot: slot)

    // Draw list: stored strokes (visible runs only) then live meshes, opaque -> blended -> additive.
    var items: [DrawItem] = []
    for a in store.orderedArenas {
      let runs = a.visibleRuns
      if !runs.isEmpty {
        items.append(DrawItem(family: a.key.family, material: a.key.material, vertexBuffer: a.vertexBuffer,
                              indexBuffer: a.indexBuffer, runs: runs))
      }
    }
    items.append(contentsOf: selection.drawItems(store))
    items.append(contentsOf: frameLiveItems)
    // Opaque -> cut-out -> blended -> additive (stable within a bucket).
    let materials = materialTable
    items = items.enumerated().sorted {
      (materials[$0.element.material].blend.bucket, $0.offset) < (materials[$1.element.material].blend.bucket, $1.offset)
    }.map(\.element)

    if !loggedFirstFrame {
      loggedFirstFrame = true
      log.info("""
        first target: layout=\(String(describing: t.layout)) views=\(viewCount) size=\(t.width)x\(t.height) \
        color=\(t.colorFormat.rawValue) depth=\(t.depthFormat.rawValue) rateMaps=\(t.rateMaps.count) \
        head=\(t.originFromDevice != nil) manualOETF=\(PipelineCache.needsManualOETF(t.colorFormat))
        """)
    }

    // ---- Shadows ---------------------------------------------------------------------------
    // Opaque brush strokes into the shadow map; the real surfaces near the user receive them in the scene pass.
    var shadowUniforms: ShadowPass.Uniforms?
    var shadowReceivers: [ShadowPass.ReceiverVertex] = []
    if settings.shadows.enabled, !t.supportSurfaces.isEmpty, let head = t.originFromDevice ?? lastHeadPose,
       let shadowPass {
      let headPos = SIMD3<Float>(head.columns.3.x, head.columns.3.y, head.columns.3.z)
      let near = ShadowPass.receivers(t.supportSurfaces, head: headPos, reach: settings.shadows.reach)
      let l0 = worldFromTbRoom * SIMD4(lighting.light0Dir.x, lighting.light0Dir.y, lighting.light0Dir.z, 0)
      let toLight = simd_length(SIMD3(l0.x, l0.y, l0.z)) > 1e-6 ? simd_normalize(SIMD3(l0.x, l0.y, l0.z)) : SIMD3<Float>(0, 1, 0)
      let dir = ShadowPass.shadowDirection(towardLightWorld: toLight, lean: settings.shadows.lean)
      let casters = items.compactMap { item -> ShadowPass.Caster? in
        let m = materials[item.material]
        guard m.blend == .opaque, !m.isFallback, item.family != .particle, !item.selected else { return nil }
        return ShadowPass.Caster(vertexBuffer: item.vertexBuffer, indexBuffer: item.indexBuffer,
                                 stride: item.family.stride, runs: item.runs)
      }
      if !casters.isEmpty, !near.isEmpty,
         let fit = ShadowPass.lightFit(dir: dir, surfaces: near, head: headPos, reach: settings.shadows.reach,
                                       height: settings.shadows.height) {
        let sh = settings.shadows
        let u = ShadowPass.Uniforms(lightClipFromTbRoom: fit.clipFromWorld * worldFromTbRoom,
                                    params: SIMD4(sh.strength, sh.sharpRadius / fit.metresAcross, 0.0015,
                                                  sh.softRadius / fit.metresAcross))
        shadowPass.encodeCasters(into: cb, casters: casters, uniforms: u, canvas: ring,
                                 canvasOffset: base + Self.levelBase + plan.zeroBlock * Self.levelStride + 512)
        shadowUniforms = u
        shadowReceivers = ShadowPass.receiverVertices(near, tbRoomFromWorld: tbRoomFromWorld)
      }
    }

    // ---- Scene pass -----------------------------------------------------------------------
    let full = settings.immersion == .full
    let clear = full ? settings.fullClearColor : SIMD4<Float>(0, 0, 0, 0)
    let passes = layered ? [0] : Array(0 ..< viewCount)
    // Real objects hide paint behind them over passthrough (ADR 0014).
    let roomOccluders = !full && settings.roomOcclusion && !t.roomMeshes.isEmpty ? roomOcclusionPass : nil
    roomOccluders?.sync(t.roomMeshes)
    for e in passes {
      let pd = MTLRenderPassDescriptor()
      let c0 = pd.colorAttachments[0]!
      c0.texture = hdr
      c0.slice = layered ? 0 : e
      c0.loadAction = .clear
      c0.storeAction = .store
      c0.clearColor = MTLClearColor(red: Double(clear.x), green: Double(clear.y), blue: Double(clear.z), alpha: Double(clear.w))
      let c1 = pd.colorAttachments[1]!
      c1.texture = glow
      c1.slice = layered ? 0 : e
      c1.loadAction = .clear
      c1.storeAction = .store
      c1.clearColor = MTLClearColor(red: SceneFormats.glowFar, green: 0, blue: 0, alpha: 0)
      let depth = t.depthTextures[layered ? 0 : min(e, t.depthTextures.count - 1)]
      pd.depthAttachment.texture = depth
      pd.depthAttachment.loadAction = .clear
      pd.depthAttachment.storeAction = .store
      pd.depthAttachment.clearDepth = 0
      if t.depthFormat == .depth32Float_stencil8 {
        pd.stencilAttachment.texture = depth
        pd.stencilAttachment.loadAction = .clear
        pd.stencilAttachment.storeAction = .store
      }
      pd.rasterizationRateMap = t.rateMaps.isEmpty ? nil : t.rateMaps[layered ? 0 : min(e, t.rateMaps.count - 1)]
      if layered { pd.renderTargetArrayLength = viewCount }

      guard let enc = cb.makeRenderCommandEncoder(descriptor: pd) else { continue }
      enc.label = "Plume.Scene\(layered ? "" : ".eye\(e)")"
      setViewsAndAmplification(enc, t, layered: layered, eye: e)
      enc.setCullMode(.none)
      enc.setFrontFacing(.clockwise)
      enc.setVertexBuffer(ring, offset: frameOff, index: Int(PLBindFrame.rawValue))
      enc.setFragmentBuffer(ring, offset: frameOff, index: Int(PLBindFrame.rawValue))
      enc.setVertexBuffer(ring, offset: viewOff, index: Int(PLBindView.rawValue))
      enc.setFragmentBuffer(ring, offset: viewOff, index: Int(PLBindView.rawValue))
      enc.setVertexBuffer(ring, offset: canvasOff, index: Int(PLBindCanvas.rawValue))
      enc.setFragmentBuffer(ring, offset: canvasOff, index: Int(PLBindCanvas.rawValue))
      enc.setVertexTexture(waveformTextures[audioSlot], index: Int(PLTexWaveform.rawValue))
      enc.setVertexTexture(fftTextures[audioSlot], index: Int(PLTexFFT.rawValue))
      enc.setVertexSamplerState(audioSampler, index: Int(PLSamplerAudio.rawValue))
      enc.setFragmentTexture(waveformTextures[audioSlot], index: Int(PLTexWaveform.rawValue))
      enc.setFragmentTexture(fftTextures[audioSlot], index: Int(PLTexFFT.rawValue))
      enc.setFragmentSamplerState(audioSampler, index: Int(PLSamplerAudio.rawValue))
      var dp = PLDrawParams(sliceBase: 0, eyeBase: layered ? 0 : UInt32(e), pad0: 0, pad1: 0)
      enc.setVertexBytes(&dp, length: MemoryLayout<PLDrawParams>.size, index: Int(PLBindDraw.rawValue))

      roomOccluders?.encode(enc, meshes: t.roomMeshes, eyes: t.views.map(\.eyeWorld),
                            key: .init(amplified: amplified, viewCount: viewCount, depthFormat: t.depthFormat))
      environment.encode(enc, immersion: settings.immersion, amplified: amplified, viewCount: viewCount,
                         depthFormat: t.depthFormat)

      // Shadows go on the real surfaces after the opaque strokes (which they test against) and before the blended ones.
      var shadowsDrawn = shadowUniforms == nil
      func drawShadows() {
        guard !shadowsDrawn, let u = shadowUniforms, let shadowPass else { return }
        shadowsDrawn = true
        shadowPass.encodeReceivers(enc, vertices: shadowReceivers, uniforms: u,
                                   key: .init(amplified: amplified, viewCount: viewCount, depthFormat: t.depthFormat))
      }
      for item in items {
        let slot = materials[item.material]
        if slot.blend.bucket >= 2 { drawShadows() }
        enc.setVertexBuffer(item.vertexBuffer, offset: 0, index: Int(PLBindVertices.rawValue))
        bindMaterial(item.material, on: enc)
        // Each upstream `Pass` of the brush's shader draws the whole batch before the next one starts.
        for pass in slot.passes {
          let blend = pass.blend ?? slot.blend
          do {
            let key = PipelineCache.BrushKey(family: item.family, blend: blend, vertexFunction: pass.vertex,
                                             fragmentFunction: pass.fragment, amplified: amplified,
                                             viewCount: viewCount, depthFormat: t.depthFormat)
            enc.setRenderPipelineState(try pipelines.brushPipeline(key))
          } catch {
            log.error("brush pipeline failed (\(slot.name)): \(String(describing: error))")
            continue
          }
          enc.setDepthStencilState(pipelines.brushDepthState(blend))
          switch debugCullOverride ?? pass.cull {
          case .none: enc.setCullMode(.none)
          case .back: enc.setCullMode(.back)
          case .front: enc.setCullMode(.front)
          }
          // Every level of the nest draws the same buffers (outermost first); the brush cursor and preview draw once.
          for block in item.nestable ? plan.allBlocks : [plan.zeroBlock] {
            let levelOffset = base + Self.levelBase + block * Self.levelStride
            if item.selected {
              selection.bind(enc, block: block)
            } else {
              enc.setVertexBufferOffset(levelOffset, index: Int(PLBindFrame.rawValue))
              enc.setFragmentBufferOffset(levelOffset, index: Int(PLBindFrame.rawValue))
              enc.setVertexBufferOffset(levelOffset + 512, index: Int(PLBindCanvas.rawValue))
              enc.setFragmentBufferOffset(levelOffset + 512, index: Int(PLBindCanvas.rawValue))
            }
            for run in item.runs where run.count > 0 {
              enc.drawIndexedPrimitives(type: .triangle, indexCount: run.count, indexType: .uint32,
                                        indexBuffer: item.indexBuffer, indexBufferOffset: run.first * 4)
            }
          }
        }
        if item.selected {
          // Back to the ring, so the next draw's offset-only binds land in it again.
          let zero = base + Self.levelBase + plan.zeroBlock * Self.levelStride
          enc.setVertexBuffer(ring, offset: zero, index: Int(PLBindFrame.rawValue))
          enc.setFragmentBuffer(ring, offset: zero, index: Int(PLBindFrame.rawValue))
          enc.setVertexBuffer(ring, offset: zero + 512, index: Int(PLBindCanvas.rawValue))
          enc.setFragmentBuffer(ring, offset: zero + 512, index: Int(PLBindCanvas.rawValue))
        }
      }
      drawShadows()
      enc.endEncoding()
    }

    // ---- Bloom ----------------------------------------------------------------------------
    debugAfterScene?(cb, hdr)
    let bloomLevels: [MTLTexture]
    if bloomLerp > 0, let bloomPass {
      bloomLevels = bloomPass.encode(into: cb, source: hdr).levels
    } else {
      bloomLevels = Array(repeating: bloomBlack, count: BloomPass.octaveCount)   // never sampled (lerp 0)
    }
    // Over passthrough the bloom halo needs a depth of its own, from the nearest stroke (GlowHaloPass).
    var glowMin: MTLTexture?
    if !full, bloomLerp > 0, let glowHaloPass { glowMin = glowHaloPass.encode(into: cb, glow: glow) }
    if glowMin != nil {
      cu.glowDepthMode = 2
      (raw + compOff).storeBytes(of: cu, as: PLCompositeUniforms.self)
    }

    // ---- Composite pass -------------------------------------------------------------------
    let ck = PipelineCache.CompositeKey(colorFormat: t.colorFormat, depthFormat: t.depthFormat,
                                        amplified: amplified, viewCount: viewCount)
    let compositePSO: MTLRenderPipelineState
    let glowPSO: MTLRenderPipelineState
    let backdropPSO: MTLRenderPipelineState
    do {
      compositePSO = try pipelines.compositePipeline(ck)
      glowPSO = try pipelines.glowDepthPipeline(ck)
      backdropPSO = try pipelines.backdropDepthPipeline(ck)
    } catch {
      log.error("composite pipeline failed: \(String(describing: error))")
      t.encodePresent(cb)
      return
    }
    for e in passes {
      let pd = MTLRenderPassDescriptor()
      let c0 = pd.colorAttachments[0]!
      c0.texture = t.colorTextures[layered ? 0 : min(e, t.colorTextures.count - 1)]
      c0.loadAction = .dontCare
      c0.storeAction = .store
      let depth = t.depthTextures[layered ? 0 : min(e, t.depthTextures.count - 1)]
      pd.depthAttachment.texture = depth
      pd.depthAttachment.loadAction = .load
      pd.depthAttachment.storeAction = .store
      if t.depthFormat == .depth32Float_stencil8 {
        pd.stencilAttachment.texture = depth
        pd.stencilAttachment.loadAction = .load
        pd.stencilAttachment.storeAction = .store
      }
      pd.rasterizationRateMap = t.rateMaps.isEmpty ? nil : t.rateMaps[layered ? 0 : min(e, t.rateMaps.count - 1)]
      if layered { pd.renderTargetArrayLength = viewCount }

      guard let enc = cb.makeRenderCommandEncoder(descriptor: pd) else { continue }
      enc.label = "Plume.Composite\(layered ? "" : ".eye\(e)")"
      setViewsAndAmplification(enc, t, layered: layered, eye: e)
      enc.setCullMode(.none)
      enc.setFragmentTexture(hdr, index: Int(PLTexHDR.rawValue))
      enc.setFragmentTexture(glow, index: Int(PLTexGlow.rawValue))
      enc.setFragmentTexture(glowMin ?? glow, index: Int(PLTexGlowMin.rawValue))   // read only in glowDepthMode 2
      for (i, level) in bloomLevels.enumerated() {
        enc.setFragmentTexture(level, index: Int(PLTexBloom0.rawValue) + i)
      }
      enc.setFragmentBuffer(ring, offset: compOff, index: 1)
      var dp = PLDrawParams(sliceBase: layered ? 0 : UInt32(e), eyeBase: layered ? 0 : UInt32(e), pad0: 0, pad1: 0)
      enc.setFragmentBytes(&dp, length: MemoryLayout<PLDrawParams>.size, index: Int(PLBindDraw.rawValue))

      enc.setRenderPipelineState(compositePSO)
      enc.setDepthStencilState(pipelines.compositeColorDepthState())
      enc.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)

      // Depth the compositor needs (it clips depth 0 as beyond the far plane): additive pixels
      // get their glow distance; in full immersion, where alpha is 1 everywhere, the remaining
      // empty pixels get a far backdrop depth too. Both only fill pixels no geometry owns.
      if !full || settings.fullImmersionDepth {
        enc.setRenderPipelineState(glowPSO)
        enc.setDepthStencilState(pipelines.compositeGlowDepthState())
        enc.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
      }
      if full && settings.fullImmersionDepth {
        enc.setRenderPipelineState(backdropPSO)
        enc.setDepthStencilState(pipelines.compositeGlowDepthState())
        enc.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
      }
      referenceImages.encode(enc, target: t, amplified: amplified, layered: layered, eye: e,
                             viewUniforms: ring, viewOffset: viewOff)
      // The hand palette goes over the finished image, with depth, so it never blooms (PaletteLayer.swift).
      palette.encode(enc, target: t, amplified: amplified, layered: layered, eye: e,
                     viewUniforms: ring, viewOffset: viewOff)
      enc.endEncoding()
    }
    t.encodePresent(cb)
  }

  /// A frame with no content (waiting for tracking, or a failed pipeline): clear colour and depth.
  private func encodeClearOnly(_ t: RenderTarget, into cb: MTLCommandBuffer) {
    let layered = t.layout == .layered
    for e in (layered ? [0] : Array(0 ..< t.views.count)) {
      let pd = MTLRenderPassDescriptor()
      pd.colorAttachments[0].texture = t.colorTextures[layered ? 0 : min(e, t.colorTextures.count - 1)]
      pd.colorAttachments[0].loadAction = .clear
      pd.colorAttachments[0].clearColor = MTLClearColor(red: 0, green: 0, blue: 0, alpha: 0)
      pd.colorAttachments[0].storeAction = .store
      let depth = t.depthTextures[layered ? 0 : min(e, t.depthTextures.count - 1)]
      pd.depthAttachment.texture = depth
      pd.depthAttachment.loadAction = .clear
      pd.depthAttachment.clearDepth = 0
      pd.depthAttachment.storeAction = .store
      if t.depthFormat == .depth32Float_stencil8 {
        pd.stencilAttachment.texture = depth
        pd.stencilAttachment.loadAction = .clear
        pd.stencilAttachment.storeAction = .store
      }
      pd.rasterizationRateMap = t.rateMaps.isEmpty ? nil : t.rateMaps[layered ? 0 : min(e, t.rateMaps.count - 1)]
      if layered { pd.renderTargetArrayLength = t.views.count }
      cb.makeRenderCommandEncoder(descriptor: pd)?.endEncoding()
    }
    t.encodePresent(cb)
  }

  /// Binds a material slot's uniform block and its textures and samplers: `_MainTex`, `_BumpMap`,
  /// `_AlphaMask` and the shader's extra textures. Slots that do not have one still get a stand-in
  /// (1x1 white, or a flat normal for the bump map) because the fragment signatures always declare them.
  private func bindMaterial(_ id: MaterialSlotID, on enc: MTLRenderCommandEncoder) {
    let materialOffset = id.index * BrushMaterialTable.uniformStride
    enc.setVertexBuffer(materialBuffer, offset: materialOffset, index: Int(PLBindMaterial.rawValue))
    enc.setFragmentBuffer(materialBuffer, offset: materialOffset, index: Int(PLBindMaterial.rawValue))
    let b: SlotBinding
    if let cached = slotBindings[id] { b = cached } else {
      let slot = materialTable[id]
      func bound(_ path: String?, _ settings: SamplerSettings?, fallback: MTLTexture) -> (MTLTexture, MTLSamplerState) {
        (path.map { textureLibrary.texture(path: $0) } ?? fallback, samplerCache.state(settings ?? .default))
      }
      b = SlotBinding(
        main: bound(slot.mainTexturePath, slot.samplers[.main], fallback: textureLibrary.white),
        bump: bound(slot.textures[.bump], slot.samplers[.bump], fallback: textureLibrary.flatNormal),
        mask: bound(slot.textures[.mask], slot.samplers[.mask], fallback: textureLibrary.white),
        extras: slot.extraTextures.map { bound($0.path, $0.sampler, fallback: textureLibrary.white) })
      slotBindings[id] = b
    }
    enc.setFragmentTexture(b.main.0, index: Int(PLTexMain.rawValue))
    enc.setFragmentSamplerState(b.main.1, index: Int(PLSamplerMain.rawValue))
    enc.setFragmentTexture(b.bump.0, index: Int(PLTexBump.rawValue))
    enc.setFragmentSamplerState(b.bump.1, index: Int(PLSamplerBump.rawValue))
    enc.setFragmentTexture(b.mask.0, index: Int(PLTexMask.rawValue))
    enc.setFragmentSamplerState(b.mask.1, index: Int(PLSamplerMask.rawValue))
    for (i, e) in b.extras.enumerated() {
      enc.setFragmentTexture(e.0, index: Int(PLTexExtra0.rawValue) + i)
      enc.setFragmentSamplerState(e.1, index: Int(PLSamplerExtra0.rawValue) + i)
    }
    // Vertex stages (animated brushes) read the same maps, e.g. Fire2's displacement texture.
    enc.setVertexTexture(b.main.0, index: Int(PLTexMain.rawValue))
    enc.setVertexSamplerState(b.main.1, index: Int(PLSamplerMain.rawValue))
    for (i, e) in b.extras.enumerated() {
      enc.setVertexTexture(e.0, index: Int(PLTexExtra0.rawValue) + i)
      enc.setVertexSamplerState(e.1, index: Int(PLSamplerExtra0.rawValue) + i)
    }
  }

  private func setViewsAndAmplification(_ enc: MTLRenderCommandEncoder, _ t: RenderTarget, layered: Bool, eye: Int) {
    if layered {
      enc.setViewports(t.views.map(\.viewport))
      if t.views.count > 1 {
        var maps = (0 ..< t.views.count).map {
          MTLVertexAmplificationViewMapping(viewportArrayIndexOffset: UInt32($0), renderTargetArrayIndexOffset: UInt32($0))
        }
        enc.setVertexAmplificationCount(t.views.count, viewMappings: &maps)
      }
    } else {
      enc.setViewport(t.views[min(eye, t.views.count - 1)].viewport)
    }
  }

  // MARK: Matrix helpers

  public static func translation(_ t: SIMD3<Float>) -> simd_float4x4 {
    var m = matrix_identity_float4x4
    m.columns.3 = SIMD4(t, 1)
    return m
  }

  public static func scale(_ s: Float) -> simd_float4x4 {
    simd_float4x4(diagonal: SIMD4(s, s, s, 1))
  }
}
