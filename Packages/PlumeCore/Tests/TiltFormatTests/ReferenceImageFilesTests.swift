// Copyright 2026 100visionapps.
// Licensed under the Apache License, Version 2.0. See LICENSE.

import XCTest
import simd
import MiniZip
import PlumeMath
@testable import TiltFormat

final class ReferenceImageFilesTests: XCTestCase {
  private func makeImage(name: String, opacity: Float, pinned: Bool) -> TiltImage {
    var img = TiltImage()
    img.fileName = name
    img.filePath = name
    img.aspectRatio = 1.5
    img.transforms = [TrTransform(translation: Vec3(1, 12, 8), rotation: simd_quatf(angle: 0.4, axis: Vec3(0, 1, 0)), scale: -4)]
    img.pinStates = [pinned]
    img.tintStates = [false]
    img.groupIds = [0]
    img.opacities = [opacity]
    return img
  }

  func testImageBytesAndIndexRoundTrip() throws {
    let jpeg = Data((0 ..< 5000).map { UInt8(truncatingIfNeeded: $0 &* 31) })
    let png = Data([0x89, 0x50, 0x4E, 0x47, 1, 2, 3])
    var doc = TiltDocument()
    doc.metadata.images = [makeImage(name: "Photo.jpg", opacity: 0.5, pinned: true),
                           makeImage(name: "Sketch 2.png", opacity: 1, pinned: false)]
    doc.embedImage(jpeg, relativePath: "Photo.jpg")
    doc.embedImage(png, relativePath: "Sketch 2.png")
    let bytes = try doc.encoded()

    // The files sit at Open Brush's Media Library paths inside the zip.
    let zip = try ZipReader(data: bytes)
    XCTAssertEqual(try zip.extract("Media Library/Images/Photo.jpg"), jpeg)
    XCTAssertEqual(try zip.extract("Media Library/Images/Sketch 2.png"), png)

    // metadata.json keeps the upstream ImageIndex shape: FileName, FilePath, AspectRatio, PinStates, TintStates,
    // Transforms (scale = signed size), GroupIds; Plume's opacity under its own key.
    let meta = try JSONParser.parse(try zip.extract("metadata.json"))
    let first = try XCTUnwrap(meta["ImageIndex"]?.arrayValue?.first)
    XCTAssertEqual(first["FileName"]?.stringValue, "Photo.jpg")
    XCTAssertEqual(first["FilePath"]?.stringValue, "Photo.jpg")
    XCTAssertEqual(first["PinStates"]?.arrayValue?.count, 1)
    XCTAssertEqual(first["TintStates"]?.arrayValue?.count, 1)
    XCTAssertEqual(first["Transforms"]?.arrayValue?.count, 1)
    XCTAssertEqual(first["PlumeOpacities"]?.arrayValue?.first?.floatValue, 0.5)
    XCTAssertNil(meta["ImageIndex"]?.arrayValue?[1]["PlumeOpacities"], "opaque images write no extra key")

    let back = try TiltDocument(data: bytes)
    XCTAssertEqual(back.metadata.images.count, 2)
    let img = back.metadata.images[0]
    XCTAssertEqual(img.fileName, "Photo.jpg")
    XCTAssertEqual(img.aspectRatio, 1.5)
    XCTAssertEqual(img.pinStates, [true])
    XCTAssertEqual(img.opacities, [0.5])
    XCTAssertTrue(img.transforms[0].isApproximately(doc.metadata.images[0].transforms[0]))
    XCTAssertEqual(img.transforms[0].scale, -4)
    XCTAssertEqual(back.embeddedImageData(for: img), jpeg)
    XCTAssertEqual(back.embeddedImageData(for: back.metadata.images[1]), png)
    XCTAssertEqual(back.metadata.images[1].opacities, [1])

    // A second save is byte-identical (extra files written in a stable order).
    var again = back
    again.sourceSketchData = nil
    XCTAssertEqual(try again.encoded(), try { var d = doc; d.sourceSketchData = nil; return try d.encoded() }())
  }

  func testUnknownEntriesSurviveAndUnreferencedImagesArePruned() throws {
    var doc = TiltDocument()
    doc.extraFiles["Other/notes.txt"] = Data("hi".utf8)
    doc.embedImage(Data([1]), relativePath: "Gone.jpg")
    doc.pruneUnreferencedImages()
    XCTAssertNil(doc.extraFiles["Media Library/Images/Gone.jpg"])
    let back = try TiltDocument(data: doc.encoded())
    XCTAssertEqual(back.extraFiles["Other/notes.txt"], Data("hi".utf8))
  }

  func testFileNameLookupFallsBackToFileName() {
    var doc = TiltDocument()
    var img = TiltImage()
    img.fileName = "Tilt.png"            // Tilt Brush writes no FilePath
    doc.embedImage(Data([7]), relativePath: "Tilt.png")
    XCTAssertEqual(doc.embeddedImageData(for: img), Data([7]))
  }

  func testUniqueFileNames() {
    XCTAssertEqual(ReferenceImageFiles.uniqueFileName(base: "Photo", ext: "jpg", taken: []), "Photo.jpg")
    XCTAssertEqual(ReferenceImageFiles.uniqueFileName(base: "Photo", ext: "jpg", taken: ["photo.JPG"]), "Photo 2.jpg")
    XCTAssertEqual(ReferenceImageFiles.uniqueFileName(base: "a/b:c", ext: "png", taken: []), "a_b_c.png")
    XCTAssertEqual(ReferenceImageFiles.uniqueFileName(base: "  ", ext: "png", taken: []), "Image.png")
  }
}
