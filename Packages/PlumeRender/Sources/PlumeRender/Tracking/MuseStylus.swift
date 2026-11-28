// Copyright 2026 100visionapps.
// Licensed under the Apache License, Version 2.0. See LICENSE.
//
// A spatial stylus (Logitech Muse) on the headset (input-ui-tools-spec 1.5.5): GameController finds it and reads its
// tip and buttons, ARKit's `AccessoryTrackingProvider` tracks it in 6DoF in its own session, and its haptics tap on
// stroke start and end. `StrokeController` reads it on the render thread through `StylusSource`.
//
// visionOS 26 creates the provider with a fixed accessory list, so a newly connected stylus restarts the session;
// visionOS 27 updates the running provider. VERIFY(device): the "aim" location is the writing tip with -Z along the
// barrel; the press thresholds in `HysteresisConfig.stylusPress`.

#if os(visionOS)
import ARKit
import CoreHaptics
import Foundation
import GameController
import PlumeInput
import PlumeMath
import simd

private let log = PlumeLogger("stylus")

public final class MuseStylus: StylusSource, @unchecked Sendable {
  public struct Status: Sendable, Equatable {
    /// Connected styli by name (empty: none).
    public var connected: [String] = []
    /// ARKit is tracking one.
    public var tracked = false
    /// Where setup stands, for Settings and the logs ("waiting for permission", "tracking session failed: ...").
    public var detail = ""
    public var summary: String {
      connected.isEmpty ? "No stylus connected" : "\(connected.joined(separator: ", ")) · \(tracked ? "tracked" : "not tracked")"
    }
  }

  private let lock = NSLock()
  private var session: ARKitSession?
  private var provider: AccessoryTrackingProvider?
  /// The stylus being used and its accessory (main actor writes, render thread reads under the lock).
  private var current: (stylus: GCStylus, accessory: Accessory)?
  private var haptics: CHHapticEngine?
  private var _status = Status()
  private var _calibration: StylusCalibration
  private var observers: [NSObjectProtocol] = []
  /// Re-checks for a stylus every few seconds while none is tracked: a connect notification can be missed while the
  /// app is in the background, and a failed `Accessory`/session start is retried.
  private var retryTimer: Timer?
  private var starting = false
  /// The newest anchor from `anchorUpdates` (render thread falls back to it when `latestAnchors` is empty).
  private var streamed: AccessoryAnchor?
  private var updatesTask: Task<Void, Never>?
  /// Whether the location transform is already in world space (true) or relative to the anchor (false); decided from
  /// the first tracked anchor and logged.
  private var locationIsWorld: Bool?
  private var diag = Diagnostics()

  /// Throttled render-thread logging, so one headset session says exactly where the pen stops.
  private struct Diagnostics {
    var lastPose: TimeInterval = 0
    var lastForce: Float = -1
    var lastNoAnchor: TimeInterval = 0
    var lastState: String = ""
  }

  public init(calibration: StylusCalibration = .load()) { _calibration = calibration }

  public var status: Status { lock.lock(); defer { lock.unlock() }; return _status }

  /// The person's press range, tip offset and switches (Settings > Stylus); applied to every sample from now on.
  public var calibration: StylusCalibration {
    get { lock.lock(); defer { lock.unlock() }; return _calibration }
    set { lock.lock(); _calibration = newValue; lock.unlock() }
  }

  /// Starts watching for styli. Call once, from the main actor, while the immersive space is open.
  @MainActor public func start() {
    guard observers.isEmpty, AccessoryTrackingProvider.isSupported else {
      if !AccessoryTrackingProvider.isSupported { log.info("accessory tracking not supported here") }
      return
    }
    let center = NotificationCenter.default
    observers.append(center.addObserver(forName: .GCStylusDidConnect, object: nil, queue: .main) { [weak self] _ in
      MainActor.assumeIsolated { self?.refresh() }
    })
    observers.append(center.addObserver(forName: .GCStylusDidDisconnect, object: nil, queue: .main) { [weak self] _ in
      MainActor.assumeIsolated { self?.refresh() }
    })
    retryTimer = Timer.scheduledTimer(withTimeInterval: 3, repeats: true) { [weak self] _ in
      MainActor.assumeIsolated {
        guard let self else { return }
        let tracked = self.status.tracked
        if !tracked { self.refresh(force: self.current != nil && !self.starting && self.provider?.state != .running) }
      }
    }
    refresh()
  }

  /// Stops tracking (the immersive space closed).
  @MainActor public func stop() {
    observers.forEach(NotificationCenter.default.removeObserver)
    observers.removeAll()
    retryTimer?.invalidate()
    retryTimer = nil
    updatesTask?.cancel()
    updatesTask = nil
    lock.lock()
    streamed = nil
    locationIsWorld = nil
    let old = session
    session = nil
    provider = nil
    current = nil
    haptics = nil
    _status = Status()
    lock.unlock()
    old?.stop()
  }

  /// Picks the first spatial stylus and (re)starts tracking it. `force` restarts even when it is the same stylus (its
  /// session stopped).
  @MainActor private func refresh(force: Bool = false) {
    let all = GCStylus.styli
    let styli = all.filter { $0.productCategory == GCProductCategorySpatialStylus }
    let names = (styli.isEmpty ? all : styli).map { $0.vendorName ?? "Stylus" }
    lock.lock(); _status.connected = names; lock.unlock()
    if styli.isEmpty, !all.isEmpty {
      log.info("styli connected but none is spatial: \(all.map { "\($0.vendorName ?? "?") [\($0.productCategory)]" }); trying the first")
    }
    guard let stylus = styli.first ?? all.first else {
      if current != nil { log.info("stylus disconnected") }
      lock.lock()
      let old = session
      session = nil; provider = nil; current = nil; haptics = nil; streamed = nil; locationIsWorld = nil
      _status.tracked = false
      _status.detail = "no stylus connected (GCStylus.styli is empty)"
      lock.unlock()
      updatesTask?.cancel(); updatesTask = nil
      old?.stop()
      return
    }
    if !force, let current = current, current.stylus === stylus { return }
    guard !starting else { return }
    starting = true
    setDetail("connecting to \(stylus.vendorName ?? "stylus")")
    log.info("starting tracking for \(stylus.vendorName ?? "stylus") [\(stylus.productCategory)], input: \(stylus.input != nil), haptics: \(stylus.haptics != nil)")
    Task { @MainActor in
      defer { starting = false }
      do {
        let accessory = try await Accessory(device: stylus)
        let provider = AccessoryTrackingProvider(accessories: [accessory])
        let session = ARKitSession()
        let auth = await session.requestAuthorization(for: AccessoryTrackingProvider.requiredAuthorizations)
        log.info("accessory tracking authorization: \(auth)")
        if auth.values.contains(.denied) {
          setDetail("accessory tracking permission denied (Settings > Privacy & Security)")
          log.error("accessory tracking permission denied")
          return
        }
        try await session.run([provider])
        let engine = stylus.haptics?.createEngine(withLocality: .default)
        install(session: session, provider: provider, stylus: stylus, accessory: accessory, haptics: engine)?.stop()
        watch(provider: provider, session: session)
        setDetail("tracking session running (\(accessory.name))")
        log.info("tracking stylus \(accessory.name) (locations: \(accessory.locations.map(\.rawValue)), provider: \(provider.state))")
      } catch {
        setDetail("cannot track the stylus: \(error.localizedDescription)")
        log.error("cannot track the stylus: \(String(describing: error))")
      }
    }
  }

  /// Reads the provider's anchor updates (the render thread prefers `latestAnchors`, this keeps a copy when that is
  /// empty) and the session's events, which say when tracking stops or permission changes.
  @MainActor private func watch(provider: AccessoryTrackingProvider, session: ARKitSession) {
    updatesTask?.cancel()
    updatesTask = Task {
      await withTaskGroup(of: Void.self) { group in
        group.addTask { [weak self] in
          var first = true
          for await update in provider.anchorUpdates {
            guard let self else { return }
            if first {
              first = false
              log.info("first stylus anchor: \(update.event), tracked: \(update.anchor.isTracked)")
            }
            self.lock.lock(); self.streamed = update.anchor; self.lock.unlock()
          }
        }
        group.addTask {
          for await event in session.events {
            log.info("stylus session event: \(event)")
          }
        }
      }
    }
  }

  private func setDetail(_ detail: String) {
    lock.lock(); _status.detail = detail; lock.unlock()
  }

  /// Swaps in a new tracking session; returns the old one to stop.
  private func install(session: ARKitSession, provider: AccessoryTrackingProvider, stylus: GCStylus, accessory: Accessory,
                       haptics: CHHapticEngine?) -> ARKitSession? {
    try? haptics?.start()
    lock.lock(); defer { lock.unlock() }
    let old = self.session
    self.session = session
    self.provider = provider
    current = (stylus, accessory)
    self.haptics = haptics
    streamed = nil
    locationIsWorld = nil
    return old
  }

  // MARK: StylusSource (render thread)

  public func sample(at time: TimeInterval) -> StylusSample? {
    lock.lock()
    let provider = provider, current = current, calibration = _calibration, streamed = streamed
    lock.unlock()
    guard let provider, let current else { return nil }
    guard provider.state == .running else {
      note(state: "provider \(provider.state)")
      setTracked(false)
      return nil
    }
    guard let anchor = provider.latestAnchors.first(where: { $0.accessory.id == current.accessory.id })
            ?? streamed.flatMap({ $0.accessory.id == current.accessory.id ? $0 : nil }) else {
      if time - diag.lastNoAnchor > 3 {
        diag.lastNoAnchor = time
        log.info("stylus: provider running but no anchor yet (latestAnchors: \(provider.latestAnchors.count))")
      }
      setTracked(false)
      return nil
    }
    let a = provider.predictAnchor(for: anchor, at: time) ?? anchor
    setTracked(a.isTracked)
    note(state: a.isTracked ? "tracked" : "anchor not tracked")
    let tip = TrTransform(matrix: tipMatrix(a))
    let input = current.stylus.input
    func force(_ name: GCButtonElementName) -> Float { input?.buttons[name]?.pressedInput.value ?? 0 }
    let held: Chirality? = a.heldChirality.flatMap { $0 == .left ? .left : ($0 == .right ? .right : nil) }
    let raw = StylusSample(tip: tip, isTracked: a.isTracked, tipForce: force(.stylusTip), squeeze: force(.stylusSecondaryButton),
                           primaryPressed: input?.buttons[.stylusPrimaryButton]?.pressedInput.isPressed ?? false, held: held)
    if abs(raw.press - diag.lastForce) > 0.1 {
      diag.lastForce = raw.press
      log.info("stylus press tip \(raw.tipForce) squeeze \(raw.squeeze) primary \(raw.primaryPressed) (input: \(input != nil))")
    }
    if time - diag.lastPose > 5 {
      diag.lastPose = time
      log.info("stylus tip at \(tip.translation) tracked \(a.isTracked) held \(String(describing: held))")
    }
    return calibration.apply(raw)
  }

  /// The writing tip in world space. ARKit documents the location space as relative to an ancestor; on the first
  /// anchor we check whether that ancestor is the world (the location sits near the anchor's own world position) or the
  /// anchor (the location is a few centimetres from zero), and compose with `originFromAnchorTransform` if needed.
  private func tipMatrix(_ a: AccessoryAnchor) -> simd_float4x4 {
    let location: Accessory.LocationName = a.accessory.locations.contains(.aim) ? .aim : .grip
    let loc = a.coordinateSpace(for: location, correction: .none).ancestorFromSpaceTransformFloat().matrix
    let origin = a.originFromAnchorTransform
    lock.lock(); var isWorld = locationIsWorld; lock.unlock()
    let originT = Vec3(origin.columns.3.x, origin.columns.3.y, origin.columns.3.z)
    // Undecidable while the pen is near the world origin: both readings are close to zero there.
    if isWorld == nil, a.isTracked, simd_length(originT) > 0.3 {
      let locT = Vec3(loc.columns.3.x, loc.columns.3.y, loc.columns.3.z)
      let world = simd_distance(locT, originT) < 0.3
      isWorld = world
      lock.lock(); locationIsWorld = world; lock.unlock()
      log.info("stylus \(location.rawValue) location \(locT), anchor \(originT): treating the location as \(world ? "world" : "anchor-relative")")
    }
    return isWorld == false ? origin * loc : loc
  }

  private func note(state: String) {
    guard state != diag.lastState else { return }
    diag.lastState = state
    log.info("stylus state: \(state)")
  }

  public func tap(strength: Float) {
    lock.lock(); let engine = _calibration.haptics ? haptics : nil; lock.unlock()
    guard let engine else { return }
    let event = CHHapticEvent(eventType: .hapticTransient, parameters: [
      CHHapticEventParameter(parameterID: .hapticIntensity, value: max(0, min(1, strength))),
      CHHapticEventParameter(parameterID: .hapticSharpness, value: 0.6),
    ], relativeTime: 0)
    if let pattern = try? CHHapticPattern(events: [event], parameters: []),
       let player = try? engine.makePlayer(with: pattern) {
      try? player.start(atTime: CHHapticTimeImmediate)
    }
  }

  private func setTracked(_ tracked: Bool) {
    lock.lock()
    if _status.tracked != tracked { _status.tracked = tracked }
    lock.unlock()
  }
}
#endif
