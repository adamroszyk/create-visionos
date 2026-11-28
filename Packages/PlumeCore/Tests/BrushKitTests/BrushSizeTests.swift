// Copyright 2026 100visionapps.
// Licensed under the Apache License, Version 2.0. See LICENSE.

import XCTest
@testable import BrushKit

final class BrushSizeTests: XCTestCase {
  private let marker = SIMD2<Float>(0.05, 3)
  private let light = SIMD2<Float>(0.05, 0.2)
  private let electricity = SIMD2<Float>(0.02, 0.05)
  private let smoke = SIMD2<Float>(1, 2)

  func testEndpointsMapToTheRangeEnds() {
    for r in [marker, light, electricity, smoke] {
      XCTAssertEqual(BrushSize01.size(forValue: 0, range: r), r.x, accuracy: r.x * 1e-5)
      XCTAssertEqual(BrushSize01.size(forValue: 1, range: r), r.y, accuracy: r.y * 1e-5)
      XCTAssertEqual(BrushSize01.value(forSize: r.x, range: r), 0, accuracy: 1e-6)
      XCTAssertEqual(BrushSize01.value(forSize: r.y, range: r), 1, accuracy: 1e-6)
    }
  }

  func testSquareRootLerpValues() {
    // size = lerp(sqrt(min), sqrt(max), t)^2 (PointerScript.cs:108-143).
    XCTAssertEqual(BrushSize01.size(forValue: 0.5, range: marker), 0.9561492, accuracy: 1e-5)  // 9.6 cm, not 15 cm
    XCTAssertEqual(BrushSize01.size(forValue: 0.25, range: marker), 0.3608619, accuracy: 1e-5)
    XCTAssertEqual(BrushSize01.size(forValue: 0.75, range: marker), 1.8358619, accuracy: 1e-5)
    // 5 cm Marker sits at 0.32 of the travel (linear would be 0.15).
    XCTAssertEqual(BrushSize01.value(forSize: 0.5, range: marker), 0.320529, accuracy: 1e-5)
    // Narrow ranges are nearly linear; wide ones are strongly bent.
    XCTAssertEqual(BrushSize01.size(forValue: 0.5, range: light), 0.1125, accuracy: 1e-6)
    XCTAssertEqual(BrushSize01.size(forValue: 0.5, range: electricity), 0.0333114, accuracy: 1e-6)
    XCTAssertEqual(BrushSize01.size(forValue: 0.5, range: smoke), 1.4571068, accuracy: 1e-6)
  }

  func testRoundTrip() {
    for r in [marker, light, electricity, smoke, SIMD2<Float>(0.01, 1.25), SIMD2<Float>(0.025, 0.075)] {
      for i in 0 ... 20 {
        let t = Float(i) / 20
        let back = BrushSize01.value(forSize: BrushSize01.size(forValue: t, range: r), range: r)
        XCTAssertEqual(back, t, accuracy: 2e-5, "range \(r) t \(t)")
      }
    }
  }

  func testOutOfRangeInputsClampLikeUnity() {
    // Setter: t is clamped to [0, 1]. Getter: Mathf.InverseLerp clamps to [0, 1].
    XCTAssertEqual(BrushSize01.size(forValue: -3, range: marker), marker.x, accuracy: 1e-6)
    XCTAssertEqual(BrushSize01.size(forValue: 7, range: marker), marker.y, accuracy: 1e-5)
    XCTAssertEqual(BrushSize01.value(forSize: 100, range: marker), 1)
    XCTAssertEqual(BrushSize01.value(forSize: 0.0001, range: marker), 0)
    XCTAssertEqual(BrushSize01.value(forSize: 5, range: SIMD2(1, 1)), 0, "degenerate range")
    XCTAssertEqual(BrushSize01.clamp(9, to: light), 0.2)
    XCTAssertEqual(BrushSize01.clamp(0, to: light), 0.05)
  }

  func testAwakeDefaultsAndFirstBrushStartsAtHalf() {
    var s = BrushSizeState()
    XCTAssertEqual(s.sizeAbsolute, 1)
    XCTAssertEqual(s.range, SIMD2<Float>(1, 2))
    XCTAssertNil(s.lastUsedCanvasSize)
    s.setBrush(range: light)
    XCTAssertEqual(s.size01, 0.5, accuracy: 1e-5)
    XCTAssertEqual(s.sizeAbsolute, 0.1125, accuracy: 1e-6)
    XCTAssertEqual(try XCTUnwrap(s.lastUsedCanvasSize), 0.1125, accuracy: 1e-6)
  }

  func testSizeIsCarriedAcrossBrushesInAbsoluteUnitsAndClamped() throws {
    // BRG-04: Marker at 0.935 -> Light: upstream gives 0.2 (clamped), remembers it, and brings it back.
    var s = BrushSizeState(range: marker, size01: 0.5)
    s.setSize01AndMarkUsed(0.935)
    XCTAssertEqual(s.sizeAbsolute, 2.66996, accuracy: 1e-4)
    s.setBrush(range: light)
    XCTAssertEqual(s.sizeAbsolute, 0.2, accuracy: 1e-7)
    XCTAssertEqual(s.size01, 1, accuracy: 1e-6)
    XCTAssertEqual(try XCTUnwrap(s.lastUsedCanvasSize), 0.2, accuracy: 1e-7)
    s.setBrush(range: marker)
    XCTAssertEqual(s.sizeAbsolute, 0.2, accuracy: 1e-7, "the clamped size is what comes back")
    XCTAssertEqual(s.size01, 0.1482367, accuracy: 1e-5)
    // A size inside both ranges survives an A -> B -> A trip unchanged.
    s.setSizeAbsoluteAndMarkUsed(0.1)
    s.setBrush(range: electricity)   // clamped to 0.05
    XCTAssertEqual(s.sizeAbsolute, 0.05, accuracy: 1e-7)
    s.setBrush(range: smoke)         // clamped up to 1
    XCTAssertEqual(s.sizeAbsolute, 1, accuracy: 1e-7)
    s.setBrush(range: marker)
    XCTAssertEqual(s.sizeAbsolute, 1, accuracy: 1e-7)
  }

  func testSliderChangesAreRememberedAcrossBrushChanges() {
    // FreePaintTool: AdjustAllPointersBrushSize01 then MarkAllBrushSizeUsed.
    var s = BrushSizeState(range: marker)
    s.adjustSize01(by: 0.25)
    XCTAssertEqual(s.size01, 0.75, accuracy: 1e-5)
    let expected = BrushSize01.size(forValue: 0.75, range: marker)
    s.setBrush(range: SIMD2(0.025, 3))
    XCTAssertEqual(s.sizeAbsolute, expected, accuracy: 1e-5)
    s.adjustSize01(by: 5)
    XCTAssertEqual(s.size01, 1, accuracy: 1e-6)
    s.adjustSize01(by: -9)
    XCTAssertEqual(s.size01, 0, accuracy: 1e-6)
  }

  func testCanvasScaleIsDividedOutOfTheRememberedSize() throws {
    // Remembered in canvas units: absolute / canvasScale; re-applied as canvasScale * remembered.
    var s = BrushSizeState(range: marker, size01: 0.5, canvasScale: 1)
    s.setSizeAbsoluteAndMarkUsed(1, canvasScale: 2)
    XCTAssertEqual(try XCTUnwrap(s.lastUsedCanvasSize), 0.5, accuracy: 1e-7)
    s.canvasScaleChanged(to: 4)
    XCTAssertEqual(s.sizeAbsolute, 2, accuracy: 1e-6)
    s.canvasScaleChanged(to: 100)  // clamped to the brush range
    XCTAssertEqual(s.sizeAbsolute, 3, accuracy: 1e-6)
    s.setBrush(range: light, canvasScale: 1)
    XCTAssertEqual(s.sizeAbsolute, 0.2, accuracy: 1e-7)
  }

  func testPerBrushRangesFromTheCatalog() throws {
    let cat = try BrushCatalog.bundled()
    XCTAssertEqual(try XCTUnwrap(cat.descriptor(named: "Marker")).sizeRange, SIMD2<Float>(0.05, 3))
    XCTAssertEqual(try XCTUnwrap(cat.descriptor(named: "Light")).sizeRange, SIMD2<Float>(0.05, 0.2))
    XCTAssertEqual(try XCTUnwrap(cat.descriptor(named: "Electricity")).sizeRange, SIMD2<Float>(0.02, 0.05))
    XCTAssertEqual(try XCTUnwrap(cat.descriptor(named: "Smoke")).sizeRange, SIMD2<Float>(1, 2))
    XCTAssertEqual(try XCTUnwrap(cat.descriptor(named: "Embers")).sizeRange, SIMD2<Float>(0.025, 0.075))
    // Every picker brush has a proper range and the sqrt lerp spans it.
    for b in cat.pickerBrushes {
      XCTAssertGreaterThan(b.sizeRange.y, b.sizeRange.x, b.name)
      XCTAssertGreaterThan(b.sizeRange.x, 0, b.name)
      XCTAssertEqual(BrushSize01.size(forValue: 1, range: b.sizeRange), b.sizeRange.y, accuracy: b.sizeRange.y * 1e-5, b.name)
    }
    // Startup size: Light at 0.5.
    let startup = BrushSizeState(range: try XCTUnwrap(cat.defaultBrush).sizeRange, size01: BrushDefaults.size01)
    XCTAssertEqual(startup.sizeAbsolute, 0.1125, accuracy: 1e-6)
  }
}
