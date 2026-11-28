// swift-tools-version:6.0
//
// PlumeRender: Metal renderer for Plume (visionOS via CompositorServices, macOS for PlumeLab,
// the offscreen CLI and golden images). See docs/specs/renderer-spec.md section 2.
//
// `.metal` files are compiled into default.metallib by Xcode (xcodebuild). Command-line
// `swift build` / `swift run` do not compile Metal, so RenderDevice falls back to compiling the
// bundled sources at runtime (development and tests only).

import PackageDescription

let package = Package(
  name: "PlumeRender",
  platforms: [.macOS("15.0"), .visionOS("26.0")],
  products: [
    .library(name: "PlumeRender", targets: ["PlumeRender"]),
    .executable(name: "plume-render", targets: ["PlumeRenderCLI"]),
  ],
  dependencies: [.package(path: "../PlumeCore")],
  targets: [
    // C target: structs and binding indices shared by Swift and MSL (byte offsets are normative).
    .target(name: "PlumeShaderTypes"),
    .target(
      name: "PlumeRender",
      dependencies: [
        "PlumeShaderTypes",
        .product(name: "PlumeMath", package: "PlumeCore"),
        .product(name: "PlumeInput", package: "PlumeCore"),
        .product(name: "PlumeUI", package: "PlumeCore"),
        .product(name: "BrushKit", package: "PlumeCore"),
        .product(name: "StrokeKit", package: "PlumeCore"),
        .product(name: "TiltFormat", package: "PlumeCore"),
      ],
      resources: [.process("Shaders")],
      swiftSettings: [.swiftLanguageMode(.v5)]
    ),
    // `swift run plume-render <file.tilt> out.png`: offscreen render on the Mac GPU.
    .executableTarget(
      name: "PlumeRenderCLI",
      dependencies: [
        "PlumeRender",
        .product(name: "PlumeMath", package: "PlumeCore"),
        .product(name: "BrushKit", package: "PlumeCore"),
        .product(name: "TiltFormat", package: "PlumeCore"),
      ],
      swiftSettings: [.swiftLanguageMode(.v5)]
    ),
    .testTarget(
      name: "PlumeRenderTests",
      dependencies: ["PlumeRender", "PlumeShaderTypes",
                     .product(name: "StrokeKit", package: "PlumeCore"),
                     .product(name: "TiltFormat", package: "PlumeCore"),
                     .product(name: "PlumeMath", package: "PlumeCore"),
                     .product(name: "PlumeInput", package: "PlumeCore"),
                     .product(name: "PlumeUI", package: "PlumeCore"),
                     .product(name: "BrushKit", package: "PlumeCore")],
      swiftSettings: [.swiftLanguageMode(.v5)]
    ),
  ]
)
