// Copyright 2026 100visionapps.
// Licensed under the Apache License, Version 2.0. See LICENSE.
//
// Turning a picked photo or file into a reference image (TLS-27): decode with ImageIO, take the left image of a
// spatial (stereo) photo, apply its orientation, cap its size, and re-encode it as JPEG (or PNG when it has
// transparency), the formats Tilt Brush and Open Brush read from `Media Library/Images` (ReferenceImageCatalog.cs:301).
//
// Spatial photos: an HEIC from Apple Vision Pro or iPhone holds a stereo pair described by `kCGImagePropertyGroups`
// (`kCGImagePropertyGroupTypeStereoPair`, `kCGImagePropertyGroupImageIndexLeft`), ImageIO in the visionOS 26/27 SDK.

import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

nonisolated struct ImportedReferenceImage: @unchecked Sendable {
  var image: CGImage
  /// The bytes to embed in the .tilt (JPEG or PNG).
  var data: Data
  /// "jpg" or "png".
  var fileExtension: String
  /// Width / height.
  var aspect: Float
  /// True when the source was a stereo pair and its left image was used.
  var wasStereo: Bool
}

nonisolated enum ReferenceImageImport {
  /// Longest side in pixels. Sharp enough for a 1-2 m image in the headset; Open Brush on Quest limits its own
  /// imports to 1024 (docs.openbrush.app), so a shared sketch may show a softer copy there.
  static let maxPixelSize = 2048

  enum Failure: LocalizedError {
    case unreadable
    var errorDescription: String? { String(localized: "That file is not an image Create Brush can read.") }
  }

  /// The image index to show: the left eye of a stereo pair, else the primary image.
  static func displayIndex(of source: CGImageSource) -> (index: Int, stereo: Bool) {
    if let props = CGImageSourceCopyProperties(source, nil) as? [CFString: Any],
       let groups = props[kCGImagePropertyGroups] as? [[CFString: Any]] {
      for g in groups where (g[kCGImagePropertyGroupType] as? String) == (kCGImagePropertyGroupTypeStereoPair as String) {
        if let left = g[kCGImagePropertyGroupImageIndexLeft] as? Int, left < CGImageSourceGetCount(source) {
          return (left, true)
        }
      }
    }
    return (CGImageSourceGetPrimaryImageIndex(source), false)
  }

  /// Decodes `data` (any ImageIO format: HEIC, JPEG, PNG, ...). Heavy: call off the main actor.
  static func decode(_ data: Data) throws -> ImportedReferenceImage {
    guard let source = CGImageSourceCreateWithData(data as CFData, nil), CGImageSourceGetCount(source) > 0 else {
      throw Failure.unreadable
    }
    let (index, stereo) = displayIndex(of: source)
    let options: [CFString: Any] = [
      kCGImageSourceCreateThumbnailFromImageAlways: true,
      kCGImageSourceCreateThumbnailWithTransform: true,     // EXIF orientation
      kCGImageSourceThumbnailMaxPixelSize: maxPixelSize,
      kCGImageSourceShouldCacheImmediately: true,
    ]
    guard let image = CGImageSourceCreateThumbnailAtIndex(source, index, options as CFDictionary),
          image.width > 0, image.height > 0 else { throw Failure.unreadable }
    let hasAlpha: Bool = {
      switch image.alphaInfo {
      case .none, .noneSkipFirst, .noneSkipLast: return false
      default: return true
      }
    }()
    let type = hasAlpha ? UTType.png : UTType.jpeg
    let out = NSMutableData()
    guard let dest = CGImageDestinationCreateWithData(out, type.identifier as CFString, 1, nil) else { throw Failure.unreadable }
    CGImageDestinationAddImage(dest, image, [kCGImageDestinationLossyCompressionQuality: 0.9] as CFDictionary)
    guard CGImageDestinationFinalize(dest) else { throw Failure.unreadable }
    return ImportedReferenceImage(image: image, data: out as Data, fileExtension: hasAlpha ? "png" : "jpg",
                                  aspect: Float(image.width) / Float(image.height), wasStereo: stereo)
  }

  /// Decodes an embedded image file for display (already capped and oriented when Plume wrote it).
  static func image(from data: Data) -> CGImage? {
    guard let source = CGImageSourceCreateWithData(data as CFData, nil), CGImageSourceGetCount(source) > 0 else { return nil }
    let options: [CFString: Any] = [
      kCGImageSourceCreateThumbnailFromImageAlways: true,
      kCGImageSourceCreateThumbnailWithTransform: true,
      kCGImageSourceThumbnailMaxPixelSize: maxPixelSize,
    ]
    return CGImageSourceCreateThumbnailAtIndex(source, displayIndex(of: source).index, options as CFDictionary)
  }
}
