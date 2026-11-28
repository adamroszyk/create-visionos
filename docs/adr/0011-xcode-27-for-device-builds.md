# ADR 0011: Build for a visionOS 27 headset with Xcode 27 (deployment target stays 26.0)

- Status: Accepted
- Date: 2026-10-09
- Amends: ADR 0010 (toolchain and deployment targets)

## Context
ADR 0010 pins builds to Xcode 26.x. The development Vision Pro now runs **visionOS 27.0.1**, and Xcode 26.6 has no device support for it, so it cannot install or debug on that headset. Xcode 26.6 also lacks the Metal Toolchain component on this Mac.

## Decision
- **Day-to-day development and device runs use Xcode 27** (the default `xcode-select` on the dev Mac).
- **The deployment target stays visionOS 26.0.** Nothing in the app may require a visionOS 27 API (ADR 0010 already puts `USDKit` and `LowLevelRenderer` out of scope).
- **Release builds** for App Store upload keep following ADR 0010 (Xcode 26.x) until a new ADR changes it. Xcode 26.6 stays installed side by side (`DEVELOPER_DIR=/Applications/Xcode-26.6.0.app/Contents/Developer`) so a release-toolchain build can be checked.

## Consequences
- The app is built with the visionOS 27 SDK and must be checked on a 26.x runtime before release (a visionOS 26.1 simulator runtime is installed).
- CI keeps targeting `macos-26` with Xcode 26.x (QA spec), so it will catch accidental 27-only API use.
