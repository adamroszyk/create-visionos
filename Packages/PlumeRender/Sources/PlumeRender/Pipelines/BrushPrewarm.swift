// Copyright 2026 100visionapps.
// Licensed under the Apache License, Version 2.0. See LICENSE.
//
// No stall the first time you reach for a brush. A brush's shaders compile into pipeline states, and its textures
// decode from disk, the first time it is drawn; done on the render thread that is a frame (or ten) dropped at the
// exact moment of the first pinch. This builds them ahead of time on a background queue, the brush you hold and the
// ones on the palette's first page first, so by the time one is chosen it is already compiled.
//
// The pipelines depend on the output's formats (stereo layout, depth format), which only the first frame knows, so
// the work starts then. Requests made earlier wait; asking again for a brush already built costs nothing.

import BrushKit
import Foundation
import Metal
import StrokeKit

/// The part of a pipeline key that comes from the render target rather than the brush.
struct PrewarmFormats: Hashable {
  var amplified: Bool
  var viewCount: Int
  var depthFormat: MTLPixelFormat
}

final class BrushPrewarmer: @unchecked Sendable {
  private let catalog: BrushCatalog
  private let table: BrushMaterialTable
  private let pipelines: PipelineCache
  private let textures: TextureLibrary
  private let queue = DispatchQueue(label: "Plume.Prewarm", qos: .utility)

  private let lock = NSLock()
  private var pending: [UUID] = []
  private var formats: PrewarmFormats?
  private var running = false
  private var done = Set<UUID>()
  /// Pipelines and brushes built so far, and the time spent (diagnostics and tests).
  private(set) var builtPipelines = 0
  private(set) var builtBrushes = 0
  private(set) var seconds: Double = 0

  init(catalog: BrushCatalog, table: BrushMaterialTable, pipelines: PipelineCache, textures: TextureLibrary) {
    self.catalog = catalog
    self.table = table
    self.pipelines = pipelines
    self.textures = textures
  }

  /// The pipeline keys drawing `brush` takes in `formats`: one per pass of its shader. Empty for a brush with no
  /// drawable geometry family. Pure (tests read it).
  func keys(forBrush guid: UUID, formats f: PrewarmFormats) -> [PipelineCache.BrushKey] {
    guard let desc = catalog.descriptor(for: catalog.resolveForLoad(guid)),
          let geometry = desc.geometryConfig.vertexFamily,
          let slot = table.slot(for: guid) else { return [] }
    return slot.passes.map { pass in
      PipelineCache.BrushKey(family: geometry, blend: pass.blend ?? slot.blend, vertexFunction: pass.vertex,
                             fragmentFunction: pass.fragment, amplified: f.amplified, viewCount: f.viewCount,
                             depthFormat: f.depthFormat)
    }
  }

  /// The target formats the first frame reported (nil before it).
  var knownFormats: PrewarmFormats? { lock.lock(); defer { lock.unlock() }; return formats }

  /// Asks for `brushes` to be built, in this order after what is already waiting; `urgent` puts them in front (the
  /// brush the user just picked). Starts at once if the formats are known, else with the first frame.
  func request(_ brushes: [UUID], urgent: Bool = false) {
    lock.lock()
    let fresh = brushes.filter { !done.contains($0) }
    if urgent {
      pending.removeAll { fresh.contains($0) }
      pending.insert(contentsOf: fresh, at: 0)
    } else {
      pending.append(contentsOf: fresh.filter { !pending.contains($0) })
    }
    lock.unlock()
    kick()
  }

  /// The render thread reports the target's formats on every frame; the first report starts the work.
  func noteFormats(_ f: PrewarmFormats) {
    lock.lock()
    let first = formats == nil
    if first { formats = f }
    lock.unlock()
    if first { kick() }
  }

  private func kick() {
    lock.lock()
    guard formats != nil, !running, !pending.isEmpty else { lock.unlock(); return }
    running = true
    lock.unlock()
    queue.async { [self] in drain() }
  }

  private func drain() {
    while true {
      lock.lock()
      guard let f = formats, !pending.isEmpty else { running = false; lock.unlock(); return }
      let guid = pending.removeFirst()
      lock.unlock()
      build(guid, formats: f)
    }
  }

  /// Builds one brush now, on the calling thread. Returns the number of pipelines it had to compile.
  @discardableResult
  func build(_ guid: UUID, formats f: PrewarmFormats) -> Int {
    let t0 = CFAbsoluteTimeGetCurrent()
    var made = 0
    for key in keys(forBrush: guid, formats: f) where !pipelines.hasBrushPipeline(key) {
      if (try? pipelines.brushPipeline(key)) != nil { made += 1 }
    }
    if let id = table.slotID(for: guid) { _ = table.texturePaths(for: [id]).map { textures.texture(path: $0) } }
    let dt = CFAbsoluteTimeGetCurrent() - t0
    lock.lock()
    done.insert(guid)
    builtPipelines += made
    builtBrushes += 1
    seconds += dt
    lock.unlock()
    return made
  }

  /// Waits for the queue to run dry (tests).
  func waitUntilIdle(timeout: TimeInterval = 120) -> Bool {
    let deadline = Date().addingTimeInterval(timeout)
    while Date() < deadline {
      lock.lock(); let idle = !running && pending.isEmpty; lock.unlock()
      if idle { return true }
      Thread.sleep(forTimeInterval: 0.01)
    }
    return false
  }
}
