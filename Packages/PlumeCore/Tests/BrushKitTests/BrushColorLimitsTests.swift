// Copyright 2026 100visionapps.
// Licensed under the Apache License, Version 2.0. See LICENSE.

import XCTest
@testable import BrushKit

final class BrushColorLimitsTests: XCTestCase {
  private let lightLimits = BrushColorLimits(luminanceMin: 0.04, saturationMax: 1)
  private let hypercolor = BrushColorLimits(luminanceMin: 0.04, saturationMax: 0.98)

  private func assertColor(_ a: SIMD4<Float>, _ b: SIMD4<Float>, accuracy: Float = 1e-5,
                           file: StaticString = #filePath, line: UInt = #line) {
    for i in 0 ..< 4 { XCTAssertEqual(a[i], b[i], accuracy: accuracy, "component \(i): \(a) vs \(b)", file: file, line: line) }
  }

  func testDescriptorLimitsMatchTheReport() throws {
    let cat = try BrushCatalog.bundled()
    let lum = cat.pickerBrushes.filter { $0.colorLimits.luminanceMin == 0.04 }.map(\.name)
    XCTAssertEqual(lum.count, 20)
    XCTAssertEqual(Set(lum), ["Highlighter", "SoftHighlighter", "Light", "Fire", "Embers", "Smoke", "Snow", "Rainbow", "Stars",
                              "VelvetInk", "Waveform", "Electricity", "Streamers", "Hypercolor", "Bubbles", "HyperGrid",
                              "LightWire", "ChromaticWave", "Dots", "Comet"])
    let sat = cat.pickerBrushes.filter { $0.colorLimits.saturationMax == 0.98 }.map(\.name)
    XCTAssertEqual(Set(sat), ["Highlighter", "VelvetInk", "Waveform", "Hypercolor", "NeonPulse", "LightWire", "ChromaticWave"])
    XCTAssertEqual(try XCTUnwrap(cat.descriptor(named: "Marker")).colorLimits, .none)
    XCTAssertEqual(try XCTUnwrap(cat.descriptor(named: "Light")).colorLimits, lightLimits)
  }

  func testClampLuminanceLiftsDarkColoursToTheMinimum() {
    // Black -> grey 0.04.
    assertColor(lightLimits.clampLuminance(SIMD4(0, 0, 0, 1)), SIMD4(0.04, 0.04, 0.04, 1))
    // (0.04, 0, 0): l = 0.02, s = 1. Lifting l to 0.04 gives t2 = 0.08, t1 = 0 -> (0.08, 0, 0).
    assertColor(lightLimits.clampLuminance(SIMD4(0.04, 0, 0, 1)), SIMD4(0.08, 0, 0, 1))
    // Alpha is preserved.
    XCTAssertEqual(lightLimits.clampLuminance(SIMD4(0, 0, 0, 0.5)).w, 0.5)
    // Bright enough: returned untouched, bit for bit.
    let blue = SIMD4<Float>(0.2, 0.2, 0.9019608, 1)
    XCTAssertEqual(lightLimits.clampLuminance(blue), blue)
    XCTAssertEqual(lightLimits.clampLuminance(SIMD4(1, 1, 1, 1)), SIMD4(1, 1, 1, 1))
    // Exactly at the minimum: untouched.
    let atMin = SIMD4<Float>(0.04, 0.04, 0.04, 1)
    XCTAssertEqual(lightLimits.clampLuminance(atMin), atMin)
    // No minimum: nothing changes.
    XCTAssertEqual(BrushColorLimits.none.clampLuminance(SIMD4(0, 0, 0, 1)), SIMD4(0, 0, 0, 1))
  }

  func testHDRColoursPassThrough() {
    let hdr = SIMD4<Float>(2, 0.5, 0.5, 1)
    XCTAssertEqual(lightLimits.clampLuminance(hdr), hdr)
    XCTAssertEqual(hypercolor.constrainPicked(hdr), hdr)
    XCTAssertEqual(hypercolor.colorAfterBrushChange(hdr), hdr)
  }

  func testBrushColorControllerClampsLuminanceOnly() {
    // The setter never limits saturation: a fully saturated red stays red on Hypercolor (0.98 max).
    let red = SIMD4<Float>(1, 0, 0, 1)
    XCTAssertEqual(hypercolor.apply(to: red), red)
    assertColor(hypercolor.apply(to: SIMD4(0, 0, 0, 1)), SIMD4(0.04, 0.04, 0.04, 1))
  }

  func testBrushChangeKeepsAnOverSaturatedColourButFixesALowLightness() {
    let red = SIMD4<Float>(1, 0, 0, 1)
    // s = 1 > 0.98 triggers a re-assignment, which is luminance-only: unchanged (BrushColorController.cs:50-63).
    XCTAssertEqual(hypercolor.colorAfterBrushChange(red), red)
    // Too dark: lifted.
    assertColor(hypercolor.colorAfterBrushChange(SIMD4(0.04, 0, 0, 1)), SIMD4(0.08, 0, 0, 1))
    // Dark and over-saturated: only the lightness is repaired, saturation stays.
    let fixed = hypercolor.colorAfterBrushChange(SIMD4(0.04, 0, 0, 1))
    XCTAssertEqual(HSL(color: fixed).s, 1, accuracy: 1e-5)
    // Within limits: untouched.
    let blue = SIMD4<Float>(0.2, 0.2, 0.9019608, 1)
    XCTAssertEqual(hypercolor.colorAfterBrushChange(blue), blue)
  }

  func testPickedColoursProjectToTheSaturationRimAndLightnessFloor() {
    // Pure red picked on Hypercolor: radius clamped to 0.98 -> (0.99, 0.01, 0.01).
    assertColor(hypercolor.constrainPicked(SIMD4(1, 0, 0, 1)), SIMD4(0.99, 0.01, 0.01, 1))
    let rim = HSL(color: hypercolor.constrainPicked(SIMD4(1, 0, 0, 1)))
    XCTAssertEqual(rim.s, 0.98, accuracy: 1e-5)
    XCTAssertEqual(rim.l, 0.5, accuracy: 1e-5)
    XCTAssertEqual(rim.h, 0, accuracy: 1e-5, "hue is kept")
    // A hue other than red keeps its hue and gets the rim saturation.
    let green = HSL(color: hypercolor.constrainPicked(SIMD4(0, 1, 0, 1)))
    XCTAssertEqual(green.h, 2, accuracy: 1e-5)
    XCTAssertEqual(green.s, 0.98, accuracy: 1e-5)
    // Black on Light: lightness floor 0.04.
    assertColor(lightLimits.constrainPicked(SIMD4(0, 0, 0, 1)), SIMD4(0.04, 0.04, 0.04, 1))
    // Inside the limits: untouched.
    let blue = SIMD4<Float>(0.2, 0.2, 0.9019608, 1)
    XCTAssertEqual(hypercolor.constrainPicked(blue), blue)
    // Both limits at once: dark saturated colour.
    let both = HSL(color: hypercolor.constrainPicked(SIMD4(0.04, 0, 0, 1)))
    XCTAssertEqual(both.s, 0.98, accuracy: 1e-5)
    XCTAssertGreaterThanOrEqual(both.l, 0.04 - 1e-6)
    // Unrestricted brush: nothing changes.
    XCTAssertEqual(BrushColorLimits.none.constrainPicked(SIMD4(1, 0, 0, 1)), SIMD4(1, 0, 0, 1))
  }

  func testHSLRoundTrip() {
    let samples: [SIMD4<Float>] = [SIMD4(1, 0, 0, 1), SIMD4(0, 1, 0, 1), SIMD4(0, 0, 1, 1), SIMD4(0.2, 0.2, 0.9019608, 1),
                                   SIMD4(0.3, 0.6, 0.1, 1), SIMD4(1, 1, 1, 1), SIMD4(0, 0, 0, 1), SIMD4(0.9, 0.5, 0.7, 0.3)]
    for c in samples { assertColor(HSL(color: c).color, c, accuracy: 1e-5) }
    let blue = HSL(color: SIMD4(0.2, 0.2, 0.9019608, 1))
    XCTAssertEqual(blue.l, 0.5509804, accuracy: 1e-6)
    XCTAssertEqual(blue.h, 4, accuracy: 1e-5)  // 240 degrees on the 0..6 scale
  }
}
