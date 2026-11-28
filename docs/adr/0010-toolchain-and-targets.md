# ADR 0010: Toolchain and deployment targets

- Status: Accepted
- Date: 2026-10-09

## Decision
- **Deployment target:** visionOS 26.0. Building takes Xcode 26.x on an Apple-silicon Mac:
  - macOS 15.6+ for Xcode 26.0–26.3;
  - macOS 26.2+ for Xcode 26.4+.

  App Store uploads have required Xcode 26 since 2026-04-28.
- **PlumeLab** (the dev harness) targets macOS 15.
- **Swift 6 language mode** in the app targets, with default MainActor isolation and approachable concurrency.
- **PlumeCore** stays on swift-tools 5.9 (Swift 5 mode, strict-concurrency warnings), so it builds and tests on any macOS host, including the 2017 Intel MacBook Pro used for planning.
- **No third-party dependencies** in the app.
- **XcodeGen** generates `Plume.xcodeproj` from `project.yml`.

## Consequences
- The visionOS 27-only APIs (`USDKit`, `LowLevelRenderer`) are out of scope until the deployment target moves to 27.
