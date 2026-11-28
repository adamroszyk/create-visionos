// Copyright 2026 100visionapps.
// Licensed under the Apache License, Version 2.0. See LICENSE.

import XCTest
import PlumeMath
import TiltFormat
@testable import SketchModel

/// A sketch opened from a .tilt keeps its embedded reference images through `makeDocument`, and drops the files of
/// images that were removed.
final class SketchReferenceImageTests: XCTestCase {
  func testSketchCarriesEmbeddedImagesToTheNextSave() throws {
    var doc = TiltDocument()
    var img = TiltImage()
    img.fileName = "Ref.jpg"
    img.filePath = "Ref.jpg"
    img.aspectRatio = 0.75
    img.transforms = [TrTransform(translation: Vec3(0, 10, 5), scale: 3)]
    img.opacities = [0.4]
    doc.metadata.images = [img]
    doc.embedImage(Data([9, 8, 7]), relativePath: "Ref.jpg")

    let sketch = Sketch(document: try TiltDocument(data: doc.encoded()), catalog: nil)
    let saved = try TiltDocument(data: sketch.makeDocument(catalog: nil).encoded())
    XCTAssertEqual(saved.metadata.images.count, 1)
    XCTAssertEqual(saved.metadata.images[0].opacities, [0.4])
    XCTAssertEqual(saved.embeddedImageData(for: saved.metadata.images[0]), Data([9, 8, 7]))

    sketch.metadata.images = []
    let pruned = sketch.makeDocument(catalog: nil)
    XCTAssertTrue(pruned.extraFiles.isEmpty)
  }
}
