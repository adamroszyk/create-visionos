// Copyright 2026 100visionapps.
// Licensed under the Apache License, Version 2.0. See LICENSE.
//
// Reference images on the app model's side (TLS-27, FR-FIL-08; docs/room-and-sharing-plan.md Workstream D).
// The sketch is the source of truth: its `metadata.images` (the .tilt `ImageIndex`) holds each image's pose, pin and
// opacity, and its `extraFiles` hold the image files (`Media Library/Images/<name>`), so saving and reopening need
// nothing more (TiltFormat/ReferenceImageFiles.swift). This controller keeps a decoded, editable list of them, writes
// every change back into the sketch, and hands the renderer the specs (`RenderSession.setReferenceImages`).
//
// Each ImageIndex entry may hold several instances of one file (Tilt Brush groups by file); each instance is one item
// here, and items are written back one entry each, which Tilt Brush and Open Brush read the same way.
// Not undoable yet; not shared over Paint Together.

import CoreGraphics
import Foundation
import Observation
import PlumeMath
import PlumeRender
import SketchModel
import TiltFormat

@Observable
final class ReferenceImageController {
  struct Item: Identifiable {
    let id: UUID
    /// File name in `Media Library/Images` (also the .tilt zip path's last part).
    var relativePath: String
    /// Nil when the sketch names a file it does not carry (kept and re-saved, not drawn).
    var image: CGImage?
    var aspect: Float
    var opacity: Float
    var pinned: Bool
    /// Canvas pose (scale = signed size). Nil until the renderer places it in front of the user.
    var transform: TrTransform?
    /// The ImageIndex entry it came from (keeps fields Plume does not edit: tint, group, layer, Open Brush extras).
    var entry: TiltImage
    /// Bumped when the picture changes, so the renderer uploads it again.
    var revision = 0

    var name: String { (relativePath as NSString).deletingPathExtension }
  }

  private(set) var items: [Item] = []
  /// The last import problem, shown under the buttons; nil when the last import worked.
  var importMessage: String?
  private(set) var importing = false

  @ObservationIgnored private weak var model: AppModel?
  @ObservationIgnored private var sketchID: ObjectIdentifier?

  init(model: AppModel) { self.model = model }

  /// Saved in place of a pose that was never placed (the space was closed): 1.5 m up, 0.8 m in front of the canvas
  /// origin, 40 cm tall, facing the canvas origin (canvas units).
  static let fallbackTransform = TrTransform(translation: Vec3(0, 15, 8), scale: 4)

  // MARK: Wiring

  /// Call once at launch, after `wireAutosave` (it chains `document.onChange`, which also fires when the sketch is
  /// replaced by a load or a new canvas).
  func wire() {
    guard let model else { return }
    let previous = model.document.onChange
    model.document.onChange = { [weak self] in
      previous?()
      self?.sketchMaybeReplaced()
    }
    model.session.referenceGrab.onPosesChanged = { [weak self] poses in
      Task { @MainActor in self?.applyPoses(poses) }
    }
    sketchMaybeReplaced()
  }

  private func sketchMaybeReplaced() {
    guard let sketch = model?.document.sketch else { return }
    let id = ObjectIdentifier(sketch)
    guard id != sketchID else { return }
    sketchID = id
    reload(from: sketch)
  }

  /// Rebuilds the list from a sketch (it was loaded, or a new canvas started).
  private func reload(from sketch: Sketch) {
    var doc = TiltDocument()
    doc.extraFiles = sketch.extraFiles
    var out: [Item] = []
    for entry in sketch.metadata.images {
      let data = doc.embeddedImageData(for: entry)
      let image = data.flatMap(ReferenceImageImport.image(from:))
      let opacities = entry.opacities
      for (i, t) in entry.transforms.enumerated() {
        out.append(Item(id: UUID(), relativePath: entry.relativePath ?? "Image.jpg", image: image,
                        aspect: entry.aspectRatio > 0 ? entry.aspectRatio : 1, opacity: opacities[i],
                        pinned: i < entry.pinStates.count ? entry.pinStates[i] : false, transform: t,
                        entry: Self.instance(of: entry, at: i)))
      }
    }
    items = out
    pushToRenderer()
  }

  /// `entry` reduced to its instance `i` (the per-instance arrays keep only that element).
  private static func instance(of entry: TiltImage, at i: Int) -> TiltImage {
    var e = entry
    func pick<T>(_ a: [T]) -> [T] { i < a.count ? [a[i]] : [] }
    e.transforms = pick(entry.transforms)
    e.pinStates = pick(entry.pinStates)
    e.tintStates = pick(entry.tintStates)
    e.groupIds = pick(entry.groupIds)
    e.layerIds = pick(entry.layerIds)
    return e
  }

  // MARK: Editing

  /// Adds a picture (from Photos or Files). It appears 0.8 m in front of you, 40 cm tall.
  func add(data: Data, suggestedName: String) async {
    importing = true
    defer { importing = false }
    do {
      let imported = try await Task.detached(priority: .userInitiated) { try ReferenceImageImport.decode(data) }.value
      let taken = Set(items.map(\.relativePath))
      let name = ReferenceImageFiles.uniqueFileName(base: suggestedName, ext: imported.fileExtension, taken: taken)
      var entry = TiltImage()
      entry.fileName = name
      entry.filePath = name
      entry.aspectRatio = imported.aspect
      model?.document.sketch.extraFiles[ReferenceImageFiles.zipPath(for: name)] = imported.data
      items.append(Item(id: UUID(), relativePath: name, image: imported.image, aspect: imported.aspect, opacity: 1,
                        pinned: false, transform: nil, entry: entry))
      importMessage = imported.wasStereo ? String(localized: "Spatial photo: showing the left image.") : nil
      commit()
    } catch {
      importMessage = error.localizedDescription
    }
  }

  func setOpacity(_ id: UUID, _ value: Double) {
    update(id) { $0.opacity = Float(min(max(value, 0), 1)) }
  }

  func setPinned(_ id: UUID, _ pinned: Bool) {
    update(id) { $0.pinned = pinned }
  }

  /// Puts the image back in front of you (the renderer places it on its next frame).
  func bringToMe(_ id: UUID) {
    update(id) { $0.transform = nil }
  }

  func flip(_ id: UUID) {
    update(id) { if var t = $0.transform { t.scale = -t.scale; $0.transform = t } }
  }

  func delete(_ id: UUID) {
    items.removeAll { $0.id == id }
    commit()   // the file goes with its last reference (Sketch.makeDocument prunes it)
  }

  private func update(_ id: UUID, _ change: (inout Item) -> Void) {
    guard let i = items.firstIndex(where: { $0.id == id }) else { return }
    change(&items[i])
    commit()
  }

  /// Poses the renderer reports: an image was placed or let go.
  func applyPoses(_ poses: [UUID: TrTransform]) {
    var changed = false
    for (id, t) in poses {
      guard let i = items.firstIndex(where: { $0.id == id }), items[i].transform != t else { continue }
      items[i].transform = t
      changed = true
    }
    if changed { commit() }
  }

  // MARK: Write-back

  /// Writes the list into the sketch (ImageIndex), tells the renderer and the autosave.
  private func commit() {
    guard let model else { return }
    let sketch = model.document.sketch
    sketch.metadata.images = items.map { item in
      var e = item.entry
      e.fileName = (item.relativePath as NSString).lastPathComponent
      e.filePath = item.relativePath
      e.aspectRatio = item.aspect
      e.transforms = [item.transform ?? Self.fallbackTransform]
      e.pinStates = [item.pinned]
      if e.tintStates.isEmpty { e.tintStates = [false] }
      if e.groupIds.isEmpty { e.groupIds = [0] }
      e.opacities = [item.opacity]
      return e
    }
    pushToRenderer()
    model.autosave?.noteChange()
  }

  private func pushToRenderer() {
    guard let model else { return }
    let specs = items.compactMap { item -> ReferenceImageSpec? in
      guard let image = item.image else { return nil }
      return ReferenceImageSpec(id: item.id, image: image, revision: item.revision, canvasTransform: item.transform,
                                aspect: item.aspect, opacity: item.opacity, pinned: item.pinned)
    }
    model.session.setReferenceImages(specs)
  }
}
