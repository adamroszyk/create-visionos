// Copyright 2026 100visionapps.
// Licensed under the Apache License, Version 2.0. See LICENSE.
//
// Still pictures of dioramas for the Sketchbook cards: each sketch (a sample or one of yours) rendered in
// miniature, in its own scene, with the same renderer the painting space uses. Rendering is slow work done one
// sketch at a time on a background queue, and the pictures are kept on disk (Caches, so the system may drop
// them) keyed by the file's name, size and modification date: a changed sketch gets a new picture.

import BrushKit
import Foundation
import PlumeRender
import TiltFormat
import UIKit

/// Renders `.tilt` files to PNG, one at a time, off the main thread.
nonisolated final class DioramaStills: @unchecked Sendable {
  /// Bump when the look of a diorama changes, so cached pictures are redone.
  static let version = 1
  /// Pictures are 4:3, this many points wide at @2x.
  static let size = (width: 640, height: 480)
  /// Larger files show the picture stored in the file instead: regenerating every stroke for a card is too slow.
  static let maxRenderedBytes = 48 * 1024 * 1024

  private let queue = DispatchQueue(label: "plume.diorama.stills", qos: .utility)
  private let catalog: BrushCatalog
  private let textureRoot: URL?
  private var renderer: DioramaRenderer?
  private var presets: [EnvironmentPreset]?

  init(catalog: BrushCatalog, textureRoot: URL? = Bundle.main.resourceURL?.appendingPathComponent("Brushes", isDirectory: true)) {
    self.catalog = catalog
    self.textureRoot = textureRoot
  }

  /// PNG bytes of the diorama of the sketch at `url`, nil when it cannot be read or drawn.
  func png(for url: URL) async -> Data? {
    await withCheckedContinuation { continuation in
      queue.async { continuation.resume(returning: self.render(url)) }
    }
  }

  private func render(_ url: URL) -> Data? {
    autoreleasepool {
      do {
        let document = try TiltDocument(contentsOf: url)
        let sketch = try SketchLoader.load(document: document, catalog: catalog)
        if renderer == nil { renderer = try DioramaRenderer(textureRoot: textureRoot, catalog: catalog) }
        if presets == nil { presets = (try? EnvironmentCatalog.bundled()) ?? [] }
        let preset = EnvironmentCatalog.selectablePreset(guid: document.metadata.environmentPreset, in: presets ?? [])
        renderer?.show(sketch, environment: preset)
        let png = renderer?.pngData(width: Self.size.width, height: Self.size.height, camera: DioramaCamera())
        renderer?.clear()
        return png
      } catch {
        return nil
      }
    }
  }
}

/// The pictures on disk and in memory, and the work of making missing ones.
@MainActor
final class DioramaThumbnails {
  private let stills: DioramaStills
  private let folder: URL?
  private let memory = NSCache<NSString, UIImage>()
  private var inFlight: [String: Task<UIImage?, Never>] = [:]

  init(catalog: BrushCatalog, folder: URL? = DioramaThumbnails.defaultFolder()) {
    stills = DioramaStills(catalog: catalog)
    self.folder = folder
    if let folder { try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true) }
    memory.countLimit = 120
  }

  static func defaultFolder() -> URL? {
    FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first?
      .appendingPathComponent("Plume/dioramas", isDirectory: true)
  }

  /// The cache key of a file: its name, size and modification date (one picture per version of the sketch).
  static func key(for url: URL) -> String {
    // A fresh URL: a URL object caches the values it read once, and the file may have changed since.
    let v = try? URL(fileURLWithPath: url.path).resourceValues(forKeys: [.fileSizeKey, .contentModificationDateKey])
    let size = v?.fileSize ?? 0
    let stamp = Int((v?.contentModificationDate ?? .distantPast).timeIntervalSince1970)
    let safe = url.deletingPathExtension().lastPathComponent.unicodeScalars
      .map { CharacterSet.alphanumerics.contains($0) ? Character($0) : "_" }
    return "\(String(safe))-\(size)-\(stamp)-v\(DioramaStills.version)"
  }

  /// A picture that is already there (memory or disk), without rendering.
  func cached(for url: URL) -> UIImage? {
    let key = Self.key(for: url)
    if let hit = memory.object(forKey: key as NSString) { return hit }
    guard let file = file(for: key), let image = UIImage(contentsOfFile: file.path) else { return nil }
    memory.setObject(image, forKey: key as NSString)
    return image
  }

  /// The diorama picture of the sketch at `url`: the cached one, or a new one rendered in the background.
  /// Several callers for one sketch share one render. Nil when the sketch is too big to render for a card or cannot
  /// be read (the caller shows the picture stored in the file).
  func image(for url: URL) async -> UIImage? {
    if let hit = cached(for: url) { return hit }
    let key = Self.key(for: url)
    if let running = inFlight[key] { return await running.value }
    let size = (try? URL(fileURLWithPath: url.path).resourceValues(forKeys: [.fileSizeKey]))?.fileSize ?? 0
    guard size <= DioramaStills.maxRenderedBytes else { return nil }
    let stills = stills
    let task = Task { [weak self] () -> UIImage? in
      guard let data = await stills.png(for: url), let image = UIImage(data: data) else { return nil }
      if let file = self?.file(for: key) { try? data.write(to: file, options: .atomic) }
      self?.memory.setObject(image, forKey: key as NSString)
      return image
    }
    inFlight[key] = task
    let image = await task.value
    inFlight[key] = nil
    return image
  }

  private func file(for key: String) -> URL? { folder?.appendingPathComponent(key).appendingPathExtension("png") }

  /// Removes the pictures of sketches that no longer exist, keeping `keep`'s versions. Called now and then.
  func prune(keeping urls: [URL]) {
    guard let folder, let names = try? FileManager.default.contentsOfDirectory(atPath: folder.path) else { return }
    let wanted = Set(urls.map { Self.key(for: $0) + ".png" })
    for name in names where !wanted.contains(name) { try? FileManager.default.removeItem(at: folder.appendingPathComponent(name)) }
  }
}
