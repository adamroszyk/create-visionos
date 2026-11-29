# Contributing to Create

Thanks for helping! Create is a small, solo-maintained project, so focused pull requests get merged fastest.

## Good first contributions
- **Brush ports and fixes.** Compare a brush against Tilt Brush or Open Brush and fix the differences. See [docs/shader-porting-guide.md](docs/shader-porting-guide.md) and [docs/06-brush-catalog.md](docs/06-brush-catalog.md).
- **Device testing.** Logitech Muse stylus, PS VR2 Sense controllers, hand tracking edge cases. See [docs/device-testing.md](docs/device-testing.md).
- **`.tilt` compatibility.** Sketches that don't open, or don't look right. Please attach the file, or a link to it, if you can share it.
- **Docs.** Anything that confused you while you were building.

## Before you start
1. Read [docs/CONTEXT.md](docs/CONTEXT.md). It lists the settled decisions (Metal + CompositorServices, Unity canvas conventions, no third-party dependencies). Changing one needs an ADR in [docs/adr/](docs/adr/).
2. For anything bigger than a bug fix, open an issue first so we can agree on the approach.

## Build and test
- App: open `CreativityGym.xcodeproj` in Xcode 27 (see the README for signing).
- Core packages, on any Mac:

```bash
cd Packages/PlumeCore && swift test -c release -Xswiftc -enable-testing
```

```bash
cd Packages/PlumeRender && swift build
```

Please run the PlumeCore tests before you open a pull request. CI runs them too.

## Code style
- Swift, 2-space indentation, and match the style of the code around your change.
- Keep `PlumeCore` platform-independent (no UIKit, SwiftUI or Metal), so it builds and tests on macOS.
- Add or update a unit test when you change geometry, the `.tilt` codec or input logic.

## Licensing of contributions
By submitting a pull request you agree that your contribution is licensed under the [Apache License 2.0](LICENSE), the project's license (Apache-2.0, section 5).

- Files ported from Tilt Brush **must keep** Google's copyright line in their header.
- If you port code from Open Brush, say so in the file header and update [NOTICE](NOTICE).
- If you add third-party assets, list them with their license in [Resources/THIRD_PARTY_ASSETS.md](Resources/THIRD_PARTY_ASSETS.md). Only add assets whose license allows redistribution.
- Don't use the name "Tilt Brush" or its logo as a product name or branding (see [docs/legal-and-licensing.md](docs/legal-and-licensing.md)).
