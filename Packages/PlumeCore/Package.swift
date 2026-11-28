// swift-tools-version:5.9
//
// PlumeCore: platform-independent core of Plume (the visionOS rewrite of Tilt Brush).
//
// Everything in this package is pure Swift + simd + Foundation (+ Apple's Compression
// framework). No Metal, RealityKit, ARKit or SwiftUI imports are allowed here, so the
// whole package builds and its tests run on any macOS host with `swift test`.
//
// The tools version is pinned to 5.9 deliberately so the package also builds on older
// toolchains (Xcode 15.2). Xcode 26 builds it unchanged; app targets set their own
// (higher) deployment targets.

import PackageDescription

let strictConcurrency: [SwiftSetting] = [
  .enableExperimentalFeature("StrictConcurrency"),
]

let package = Package(
  name: "PlumeCore",
  platforms: [
    .macOS(.v13),
    .iOS(.v17),
    .visionOS(.v1),
  ],
  products: [
    .library(name: "PlumeMath", targets: ["PlumeMath"]),
    .library(name: "MiniZip", targets: ["MiniZip"]),
    .library(name: "TiltFormat", targets: ["TiltFormat"]),
    .library(name: "BrushKit", targets: ["BrushKit"]),
    .library(name: "StrokeKit", targets: ["StrokeKit"]),
    .library(name: "SketchModel", targets: ["SketchModel"]),
    .library(name: "PlumeInput", targets: ["PlumeInput"]),
    .library(name: "PlumeUI", targets: ["PlumeUI"]),
    .library(name: "StudioKit", targets: ["StudioKit"]),
  ],
  targets: [
    // Unity-compatible math: TrTransform, quaternion helpers, StatelessRng, axis conventions.
    .target(name: "PlumeMath", swiftSettings: strictConcurrency),

    // Minimal ZIP reader/writer (stored + deflate read, stored write). No dependencies.
    .target(name: "MiniZip", swiftSettings: strictConcurrency),

    // .tilt container, metadata.json and data.sketch binary codec.
    .target(name: "TiltFormat", dependencies: ["PlumeMath", "MiniZip"], swiftSettings: strictConcurrency),

    // Brush descriptors, catalog and GUID table (data only, no rendering).
    .target(
      name: "BrushKit",
      dependencies: ["PlumeMath"],
      resources: [.process("Resources")],
      swiftSettings: strictConcurrency
    ),

    // Control-point pipeline and CPU geometry generation for every brush family.
    .target(name: "StrokeKit", dependencies: ["PlumeMath", "BrushKit", "TiltFormat"], swiftSettings: strictConcurrency),

    // Scene model (strokes, groups, layers, widgets) and the undo/redo command stack.
    .target(
      name: "SketchModel",
      dependencies: ["PlumeMath", "TiltFormat", "BrushKit", "StrokeKit"],
      swiftSettings: strictConcurrency
    ),

    // Device-independent input logic: gesture detectors, filters, world grab, InputFrame.
    .target(name: "PlumeInput", dependencies: ["PlumeMath"], swiftSettings: strictConcurrency),

    // Palette logic: layout, hit-testing, anchoring, latch, visibility, poke and gaze-pinch
    // state machines, tracking-area IDs, synthetic hands. No Metal/ARKit/SwiftUI.
    .target(name: "PlumeUI", dependencies: ["PlumeMath", "PlumeInput", "SketchModel", "BrushKit"], swiftSettings: strictConcurrency),

    // The Sketchbook on disk: file library, naming rules and atomic saves (Foundation only).
    .target(name: "StudioKit", dependencies: ["TiltFormat", "MiniZip"], swiftSettings: strictConcurrency),

    .testTarget(name: "PlumeMathTests", dependencies: ["PlumeMath"]),
    .testTarget(name: "PlumeUITests", dependencies: ["PlumeUI", "BrushKit"]),
    .testTarget(name: "PlumeInputTests", dependencies: ["PlumeInput"]),
    .testTarget(name: "MiniZipTests", dependencies: ["MiniZip"]),
    // Fixtures live in Packages/PlumeCore/Fixtures and are located via #filePath
    // (see Tests/*/Fixtures.swift), so they are shared by all test targets.
    .testTarget(name: "TiltFormatTests", dependencies: ["TiltFormat"]),
    .testTarget(name: "BrushKitTests", dependencies: ["BrushKit"]),
    .testTarget(name: "StrokeKitTests", dependencies: ["StrokeKit", "BrushKit", "TiltFormat"]),
    .testTarget(name: "SketchModelTests", dependencies: ["SketchModel"]),
    .testTarget(name: "StudioKitTests", dependencies: ["StudioKit", "TiltFormat", "MiniZip", "PlumeMath"]),
  ]
)
