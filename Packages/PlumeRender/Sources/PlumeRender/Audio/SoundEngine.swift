// Copyright 2026 100visionapps.
// Licensed under the Apache License, Version 2.0. See LICENSE.
//
// Plays Plume's interface sounds (`CueSynth`, `SoundCue`) in space. Each cue is a short mono buffer on one of a few
// player voices feeding an AVAudioEnvironmentNode, which spatializes it (HRTF) from where the control is: the tick of
// a brush button comes from the button, not from inside your head. The listener is the head pose the renderer
// already tracks. Buffers are synthesized once per sound and kept.
//
// Everything is optional and fails quiet: no audio route, an engine that will not start, or the user's "Sound
// effects" switch off just means silence. `play` is safe from any thread.

import AVFAudio
import Foundation
import simd
import PlumeMath
import PlumeUI

private let log = PlumeLogger("sound")

public final class SoundEngine: @unchecked Sendable {
  /// Cues that can sound at once; the eighth-oldest is cut for a ninth.
  public static let voiceCount = 8

  private let engine = AVAudioEngine()
  private let environment = AVAudioEnvironmentNode()
  private let monoFormat: AVAudioFormat
  private let outputFormat: AVAudioFormat
  private var voices: [AVAudioPlayerNode] = []
  private var cache: [String: AVAudioPCMBuffer] = [:]
  private var nextVoice = 0
  private let lock = NSLock()
  private var _enabled = true
  private var listenerPosition = Vec3.zero
  private var listenerForward = Vec3(0, 0, -1)
  private var listenerSet = false
  private let offline: Bool
  private var configurationObserver: NSObjectProtocol?
  private let synthQueue = DispatchQueue(label: "Plume.SoundSynth", qos: .utility)

  public private(set) var isRunning = false
  /// Cues handed to the engine (tests and diagnostics).
  public private(set) var playedCount = 0

  /// Master switch ("Sound effects" in Studio). Off drops cues instead of queuing them.
  public var isEnabled: Bool {
    get { lock.lock(); defer { lock.unlock() }; return _enabled }
    set { lock.lock(); _enabled = newValue; lock.unlock() }
  }

  /// 0...1 on top of the cues' own levels.
  public var volume: Float {
    get { engine.mainMixerNode.outputVolume }
    set { engine.mainMixerNode.outputVolume = min(max(newValue, 0), 1) }
  }

  /// `offline` renders into memory on demand (`renderOffline`) instead of to the speakers: tests, and a way to hear
  /// a cue without a headset.
  public init(offline: Bool = false) {
    self.offline = offline
    let rate = CueSynth.sampleRate
    monoFormat = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: rate, channels: 1, interleaved: false)!
    outputFormat = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: rate, channels: 2, interleaved: false)!

    engine.attach(environment)
    engine.connect(environment, to: engine.mainMixerNode, format: outputFormat)
    environment.distanceAttenuationParameters.distanceAttenuationModel = .inverse
    environment.distanceAttenuationParameters.referenceDistance = 0.6
    environment.distanceAttenuationParameters.maximumDistance = 20
    environment.distanceAttenuationParameters.rolloffFactor = 0.6
    environment.outputVolume = 1
    for _ in 0 ..< Self.voiceCount {
      let voice = AVAudioPlayerNode()
      engine.attach(voice)
      engine.connect(voice, to: environment, format: monoFormat)
      voice.renderingAlgorithm = .HRTFHQ
      voice.reverbBlend = 0
      voices.append(voice)
    }
    if offline {
      environment.outputType = .headphones      // binaural, whatever the Mac's own route is
      try? engine.enableManualRenderingMode(.offline, format: outputFormat, maximumFrameCount: 4096)
    }
  }

  deinit {
    if let o = configurationObserver { NotificationCenter.default.removeObserver(o) }
    engine.stop()
  }

  // MARK: Lifecycle

  /// Starts the audio engine (idempotent). Quiet on failure: `isRunning` says whether it worked.
  @discardableResult
  public func start() -> Bool {
    if isRunning { return true }
    #if os(iOS) || os(visionOS) || os(tvOS)
    // Ambient: mixes with other audio and follows the silent switch; this app never takes the audio session over.
    try? AVAudioSession.sharedInstance().setCategory(.ambient, mode: .default, options: [])
    try? AVAudioSession.sharedInstance().setActive(true)
    #endif
    do {
      try engine.start()
      isRunning = true
      warm()
      if !offline, configurationObserver == nil {
        // A route change (headphones, a device switch) stops the engine; bring it back.
        configurationObserver = NotificationCenter.default.addObserver(
          forName: .AVAudioEngineConfigurationChange, object: engine, queue: nil) { [weak self] _ in
          guard let self, self.isRunning else { return }
          if !self.engine.isRunning { try? self.engine.start() }
        }
      }
      return true
    } catch {
      log.error("sound engine did not start: \(error)")
      return false
    }
  }

  public func stop() {
    guard isRunning else { return }
    voices.forEach { $0.stop() }
    engine.stop()
    isRunning = false
  }

  // MARK: Playing

  /// Where the listener is: the head pose. Cues are positioned in the same (world) space.
  public func setListener(position: Vec3, forward: Vec3) {
    let f = simd_length(forward) > 1e-4 ? simd_normalize(forward) : Vec3(0, 0, -1)
    // Called every frame: only reach into AVAudio when the head has really moved (1 cm) or turned (about a degree).
    lock.lock()
    let unchanged = simd_distance(position, listenerPosition) < 0.01 && simd_dot(f, listenerForward) > 0.99985
    if !unchanged || !listenerSet { listenerPosition = position; listenerForward = f; listenerSet = true }
    lock.unlock()
    if unchanged { return }
    environment.listenerPosition = AVAudio3DPoint(x: position.x, y: position.y, z: position.z)
    // Up stays the world's up, made perpendicular to where the head looks (HeadPose carries no roll).
    var up = Vec3(0, 1, 0) - f * simd_dot(Vec3(0, 1, 0), f)
    up = simd_length(up) > 1e-4 ? simd_normalize(up) : Vec3(0, 0, 1)
    environment.listenerVectorOrientation = AVAudio3DVectorOrientation(
      forward: AVAudio3DVector(x: f.x, y: f.y, z: f.z), up: AVAudio3DVector(x: up.x, y: up.y, z: up.z))
  }

  /// Renders every sound there is into the cache on a background queue, so a cue never has to be synthesized at the
  /// moment it is wanted.
  public func warm() {
    synthQueue.async { [self] in for kind in CueSynth.warmKinds { _ = buffer(for: kind) } }
  }

  /// The cue's buffer, synthesized the first time and kept.
  private func buffer(for kind: SoundCueKind) -> AVAudioPCMBuffer? {
    let key = CueSynth.cacheKey(for: kind)
    lock.lock(); let hit = cache[key]; lock.unlock()
    if let hit { return hit }
    guard let made = Self.makeBuffer(CueSynth.samples(for: kind), format: monoFormat) else { return nil }
    lock.lock(); cache[key] = made; lock.unlock()
    return made
  }

  /// Number of sounds rendered into the cache so far (tests).
  public var cachedCount: Int { lock.lock(); defer { lock.unlock() }; return cache.count }

  /// Plays a cue now. Dropped when sound is off or the engine is not running.
  public func play(_ cue: SoundCue) {
    lock.lock()
    // `engine.isRunning` is the truth: a route change stops the engine under us, and starting a player on a stopped
    // engine raises an Objective-C exception that Swift cannot catch.
    guard _enabled, isRunning, engine.isRunning else { lock.unlock(); return }
    let voiceIndex = nextVoice
    nextVoice = (nextVoice + 1) % voices.count
    let listener = listenerPosition, forward = listenerForward
    playedCount += 1
    lock.unlock()

    guard let buffer = buffer(for: cue.kind) else { return }

    // No position: just in front of the listener, a little below the eyes, where a hand would be.
    let at = cue.position ?? (listener + forward * 0.45 + Vec3(0, -0.12, 0))
    let voice = voices[voiceIndex]
    voice.position = AVAudio3DPoint(x: at.x, y: at.y, z: at.z)
    voice.scheduleBuffer(buffer, at: nil, options: .interrupts, completionHandler: nil)
    if !voice.isPlaying { voice.play() }
  }

  /// Renders every cue that has been played since the last call (and silence after them) into one stereo buffer.
  /// Offline engines only.
  public func renderOffline(seconds: Double) -> AVAudioPCMBuffer? {
    guard offline, isRunning else { return nil }
    let total = AVAudioFrameCount(seconds * CueSynth.sampleRate)
    guard let result = AVAudioPCMBuffer(pcmFormat: outputFormat, frameCapacity: total),
          let chunk = AVAudioPCMBuffer(pcmFormat: outputFormat, frameCapacity: engine.manualRenderingMaximumFrameCount)
    else { return nil }
    var done: AVAudioFrameCount = 0
    while done < total {
      let n = min(engine.manualRenderingMaximumFrameCount, total - done)
      guard (try? engine.renderOffline(n, to: chunk)) != nil, chunk.frameLength > 0 else { break }
      for c in 0 ..< 2 {
        memcpy(result.floatChannelData![c] + Int(done), chunk.floatChannelData![c], Int(chunk.frameLength) * MemoryLayout<Float>.size)
      }
      done += chunk.frameLength
    }
    result.frameLength = done
    return result
  }

  static func makeBuffer(_ samples: [Float], format: AVAudioFormat) -> AVAudioPCMBuffer? {
    guard let b = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(samples.count)) else { return nil }
    b.frameLength = AVAudioFrameCount(samples.count)
    samples.withUnsafeBufferPointer { b.floatChannelData![0].update(from: $0.baseAddress!, count: samples.count) }
    return b
  }
}
