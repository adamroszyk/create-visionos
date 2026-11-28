// Copyright 2026 100visionapps.
// Licensed under the Apache License, Version 2.0. See LICENSE.
//
// The live diorama: a sketch and its scene in miniature that you turn with a drag and zoom with a pinch, drawn by
// the real renderer (all brushes, bloom, animation, the scene's sky and floor) into a Metal layer inside a window.
// The preview owns an engine of its own, so looking at a sketch never touches the one you are painting.

import BrushKit
import Metal
import Observation
import PlumeRender
import QuartzCore
import SwiftUI
import TiltFormat
import UIKit

/// What the viewer is showing and how it is turned. Lives on the main actor; the Metal view reads `camera` from here.
@MainActor
@Observable
final class DioramaController {
  enum State: Equatable {
    case empty
    case loading(String)
    case ready(Info)
    case failed(String)
  }

  struct Info: Equatable {
    var name: String
    var strokes: Int
    var vertices: Int
    var scene: String?
  }

  private(set) var state: State = .empty
  /// 0...1: strokes uploaded to the GPU (the engine streams big sketches in under a per-frame budget).
  private(set) var uploaded: Double = 1
  var camera = DioramaCamera()
  /// The slow turntable spin while nobody is dragging. Off with Reduce Motion (DioramaViewport).
  var spins = true
  /// Frames per second the viewer may draw. The painting space shares the GPU, so it gets less while that is open.
  var maxFrameRate: Double = 60

  @ObservationIgnored private let catalog: BrushCatalog
  @ObservationIgnored private let textureRoot: URL?
  @ObservationIgnored private(set) var renderer: DioramaRenderer?
  @ObservationIgnored private var presets: [EnvironmentPreset]?
  @ObservationIgnored private var generation = 0
  @ObservationIgnored private var lastInteraction = Date.distantPast
  @ObservationIgnored private var dragStart: DioramaCamera?
  @ObservationIgnored private var pinchStart: Float?

  init(catalog: BrushCatalog, textureRoot: URL? = Bundle.main.resourceURL?.appendingPathComponent("Brushes", isDirectory: true)) {
    self.catalog = catalog
    self.textureRoot = textureRoot
  }

  // MARK: Showing a sketch

  /// Loads the sketch at `url` into the viewer, replacing what it showed. A newer call wins over an older, slower one.
  func show(url: URL, name: String) {
    generation += 1
    let mine = generation
    state = .loading(name)
    uploaded = 0
    camera = DioramaCamera()
    let catalog = catalog
    Task {
      do {
        let (document, sketch) = try await Task.detached(priority: .userInitiated) { () -> (TiltDocument, LoadedSketch) in
          let document = try TiltDocument(contentsOf: url)
          return (document, try SketchLoader.load(document: document, catalog: catalog))
        }.value
        guard mine == generation else { return }
        let renderer = try ensureRenderer()
        if presets == nil { presets = (try? EnvironmentCatalog.bundled()) ?? [] }
        let preset = EnvironmentCatalog.selectablePreset(guid: document.metadata.environmentPreset, in: presets ?? [])
        renderer.setFrozenTime(false)
        renderer.show(sketch, environment: preset)
        let s = sketch.stats
        state = .ready(Info(name: name, strokes: s.strokesGenerated, vertices: s.vertexCount, scene: preset?.displayName))
      } catch {
        guard mine == generation else { return }
        state = .failed(String(localized: "\(name) could not be opened."))
      }
    }
  }

  /// Empties the viewer (nothing selected).
  func clear() {
    generation += 1
    state = .empty
    renderer?.clear()
  }

  /// Stops drawing and frees the viewer's GPU memory (the window closed).
  func shutdown() {
    generation += 1
    state = .empty
    renderer = nil
  }

  private func ensureRenderer() throws -> DioramaRenderer {
    if let renderer { return renderer }
    let made = try DioramaRenderer(textureRoot: textureRoot, catalog: catalog)
    renderer = made
    return made
  }

  // MARK: Turning it

  /// Called every display frame by the Metal view: the idle spin and the upload progress.
  func tick(deltaTime: TimeInterval) {
    if let progress = renderer?.uploadProgress, progress.total > 0 {
      let value = Double(progress.uploaded) / Double(progress.total)
      if abs(value - uploaded) > 0.01 || (value >= 1 && uploaded < 1) { uploaded = value }
    } else if uploaded < 1 {
      uploaded = 1
    }
    if spins, dragStart == nil, pinchStart == nil, Date().timeIntervalSince(lastInteraction) > 1.5, case .ready = state {
      camera.yaw += Float(deltaTime) * 0.35
    }
  }

  func dragChanged(_ translation: CGSize) {
    if dragStart == nil { dragStart = camera }
    guard let start = dragStart else { return }
    var c = start.orbited(dx: Float(translation.width), dy: Float(translation.height))
    c.zoom = camera.zoom
    camera = c
    lastInteraction = Date()
  }

  func dragEnded() {
    dragStart = nil
    lastInteraction = Date()
  }

  func pinchChanged(_ scale: CGFloat) {
    if pinchStart == nil { pinchStart = camera.zoom }
    guard let start = pinchStart else { return }
    camera.zoom = min(max(start / Float(max(scale, 0.05)), DioramaCamera.zoomRange.lowerBound), DioramaCamera.zoomRange.upperBound)
    lastInteraction = Date()
  }

  func pinchEnded() {
    pinchStart = nil
    lastInteraction = Date()
  }

  func resetCamera() {
    camera = DioramaCamera(yaw: camera.yaw)
    lastInteraction = Date()
  }

  /// A step of turning or zooming without a gesture: VoiceOver's adjustable and custom actions.
  func turn(by radians: Float) {
    camera.yaw += radians
    lastInteraction = Date()
  }

  func zoom(by factor: Float) {
    camera.zoom = min(max(camera.zoom * factor, DioramaCamera.zoomRange.lowerBound), DioramaCamera.zoomRange.upperBound)
    lastInteraction = Date()
  }
}

// MARK: - Metal layer in a view

/// At most one frame in flight: the display link skips a tick while the last frame is still being drawn.
private nonisolated final class FrameGate: @unchecked Sendable {
  private let lock = NSLock()
  private var inFlight = false

  func tryBegin() -> Bool {
    lock.lock(); defer { lock.unlock() }
    if inFlight { return false }
    inFlight = true
    return true
  }

  func end() {
    lock.lock(); inFlight = false; lock.unlock()
  }
}

/// A view backed by a CAMetalLayer that the renderer draws into, once per display frame. Drawing runs on its own
/// queue; at most one frame is in flight, so a slow GPU drops frames instead of queueing them.
final class DioramaMetalView: UIView {
  override class var layerClass: AnyClass { CAMetalLayer.self }
  private var metalLayer: CAMetalLayer { layer as! CAMetalLayer }

  weak var controller: DioramaController?
  private var displayLink: CADisplayLink?
  private var configuredDevice: MTLDevice?
  private let drawQueue = DispatchQueue(label: "plume.diorama.draw", qos: .userInteractive)
  private let gate = FrameGate()

  override init(frame: CGRect) {
    super.init(frame: frame)
    isOpaque = true
    backgroundColor = UIColor(red: 0.03, green: 0.03, blue: 0.06, alpha: 1)
    metalLayer.pixelFormat = DioramaRenderer.colorFormat
    metalLayer.framebufferOnly = true
    metalLayer.isOpaque = true
    metalLayer.colorspace = CGColorSpace(name: CGColorSpace.displayP3)
    metalLayer.maximumDrawableCount = 3
  }

  required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

  override func didMoveToWindow() {
    super.didMoveToWindow()
    if window == nil {
      displayLink?.invalidate()
      displayLink = nil
    } else if displayLink == nil {
      let link = CADisplayLink(target: self, selector: #selector(tick(_:)))
      link.preferredFrameRateRange = CAFrameRateRange(minimum: 24, maximum: 60, preferred: 60)
      link.add(to: .main, forMode: .common)
      displayLink = link
    }
  }

  override func layoutSubviews() {
    super.layoutSubviews()
    let scale = max(traitCollection.displayScale, 1)
    metalLayer.contentsScale = scale
    let size = CGSize(width: max(bounds.width * scale, 1), height: max(bounds.height * scale, 1))
    if metalLayer.drawableSize != size { metalLayer.drawableSize = size }
  }

  @objc private func tick(_ link: CADisplayLink) {
    guard let controller, let renderer = controller.renderer else { return }
    if Double(link.preferredFrameRateRange.preferred ?? 0) != controller.maxFrameRate {
      let rate = Float(controller.maxFrameRate)
      link.preferredFrameRateRange = CAFrameRateRange(minimum: min(24, rate), maximum: rate, preferred: rate)
    }
    controller.tick(deltaTime: link.targetTimestamp - link.timestamp)
    guard case .ready = controller.state else { return }
    guard gate.tryBegin() else { return }

    if configuredDevice !== renderer.renderDevice.device {
      metalLayer.device = renderer.renderDevice.device
      configuredDevice = renderer.renderDevice.device
    }
    let camera = controller.camera
    nonisolated(unsafe) let layer = metalLayer
    let gate = gate
    drawQueue.async {
      autoreleasepool {
        if let drawable = layer.nextDrawable() {
          renderer.render(into: drawable.texture, camera: camera, present: { $0.present(drawable) })
        }
      }
      gate.end()
    }
  }
}

private struct DioramaMetalRepresentable: UIViewRepresentable {
  let controller: DioramaController

  func makeUIView(context: Context) -> DioramaMetalView {
    let view = DioramaMetalView()
    view.controller = controller
    return view
  }

  func updateUIView(_ view: DioramaMetalView, context: Context) { view.controller = controller }
}

// MARK: - SwiftUI

/// The diorama viewer: the Metal view, a loading state, and the gestures (drag to turn, pinch to zoom, double-tap to
/// reset the view).
struct DioramaViewport: View {
  let controller: DioramaController
  @Environment(\.accessibilityReduceMotion) private var reduceMotion

  var body: some View {
    ZStack {
      DioramaMetalRepresentable(controller: controller)
        .opacity(isReady ? 1 : 0)
        .accessibilityHidden(true)
      overlay
    }
    .background(Color(red: 0.03, green: 0.03, blue: 0.06))
    .clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
    .contentShape(Rectangle())
    .gesture(DragGesture(minimumDistance: 2)
      .onChanged { controller.dragChanged($0.translation) }
      .onEnded { _ in controller.dragEnded() })
    .simultaneousGesture(MagnifyGesture()
      .onChanged { controller.pinchChanged($0.magnification) }
      .onEnded { _ in controller.pinchEnded() })
    .onTapGesture(count: 2) { controller.resetCamera() }
    .accessibilityElement(children: .ignore)
    .accessibilityLabel(Text(verbatim: accessibilityLabel))
    .accessibilityHint("A 3D preview. Drag to turn it, pinch to zoom, double tap to reset the view.")
    // VoiceOver: swipe up or down turns it; the actions rotor zooms and resets.
    .accessibilityAdjustableAction { direction in
      switch direction {
      case .increment: controller.turn(by: .pi / 6)
      case .decrement: controller.turn(by: -.pi / 6)
      @unknown default: break
      }
    }
    .accessibilityAction(named: "Zoom in") { controller.zoom(by: 0.8) }
    .accessibilityAction(named: "Zoom out") { controller.zoom(by: 1.25) }
    .accessibilityAction(named: "Reset view") { controller.resetCamera() }
    // The idle turntable is decorative motion: it stays still with Reduce Motion.
    .onChange(of: reduceMotion, initial: true) { _, reduce in controller.spins = !reduce }
  }

  private var isReady: Bool {
    if case .ready = controller.state { return true }
    return false
  }

  @ViewBuilder private var overlay: some View {
    switch controller.state {
    case .empty:
      VStack(spacing: 8) {
        Image(systemName: "cube.transparent").font(.largeTitle).foregroundStyle(.secondary)
        Text("Choose a sketch to see it as a 3D diorama").foregroundStyle(.secondary)
      }
    case .loading(let name):
      VStack(spacing: 10) {
        ProgressView()
        Text("Building \(name)…").font(.footnote).foregroundStyle(.secondary)
      }
    case .failed(let message):
      Label(message, systemImage: "exclamationmark.triangle").foregroundStyle(.orange)
    case .ready:
      if controller.uploaded < 1 {
        VStack {
          Spacer()
          ProgressView(value: controller.uploaded).frame(maxWidth: 180).padding(.bottom, 14)
        }
      }
    }
  }

  private var accessibilityLabel: String {
    switch controller.state {
    case .ready(let info): return String(localized: "3D diorama of \(info.name)")
    case .loading(let name): return String(localized: "Building the diorama of \(name)")
    case .failed(let message): return message
    case .empty: return String(localized: "No sketch selected")
    }
  }
}
