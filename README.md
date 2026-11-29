# Create: Spatial Paint Drawing

[![Core tests](https://github.com/adamroszyk/create-visionos/actions/workflows/core-tests.yml/badge.svg)](https://github.com/adamroszyk/create-visionos/actions/workflows/core-tests.yml) [![License: Apache-2.0](https://img.shields.io/badge/license-Apache--2.0-blue.svg)](LICENSE) [![App Store](https://img.shields.io/badge/App_Store-Create-black?logo=apple)](https://apps.apple.com/app/id6825845768)

<p align="center"><img src="docs/media/create-demo.gif" width="600" alt="Real Apple Vision Pro capture: castle towers, houses and golden dragons painted with Create's building brushes in a living room"></p>

**Paint with light in your room.** Create is a native Apple Vision Pro app for painting in 3D with your hands, a Logitech Muse stylus or PS VR2 Sense controllers. It is a from-scratch Swift and Metal rewrite of Google's open-source Tilt Brush, and it opens Tilt Brush and Open Brush `.tilt` sketches.

This repository is the full source of **Create 1.1**, the version on the App Store:
[apps.apple.com/app/id6825845768](https://apps.apple.com/app/id6825845768). Building it yourself is free. Buying it on the store supports development.

> Create is based on the Tilt Brush technology. It is not affiliated with, sponsored by or endorsed by Google. "Tilt Brush" is a trademark of Google LLC. See [NOTICE](NOTICE) and [docs/legal-and-licensing.md](docs/legal-and-licensing.md).

## What's inside

| | |
|---|---|
| Platform | visionOS 27 (Apple Vision Pro) |
| Rendering | CompositorServices + Metal in an `ImmersiveSpace` (mixed, progressive and full immersion), about 5,000 lines of Metal shaders |
| Brushes | The Tilt Brush catalog ported to Metal, plus about 100 procedural "Craft" and "Castle" brushes (ferns, grass, houses, towers, rails…) |
| Input | ARKit hands, Logitech Muse (`GCStylus`), PS VR2 Sense controllers |
| UI | Metal wrist palette plus SwiftUI windows and ornaments |
| Extras | SharePlay painting together, room-mesh occlusion, a sketchbook, widgets, 57 CC BY sample sketches from the Icosa Gallery |
| Language | Swift (about 98,000 lines), with no third-party dependencies (Apple frameworks only) |

## Build it

You need a Mac with **Xcode 27** and the visionOS 27 platform installed (the app targets visionOS 27; see [ADR 0011](docs/adr/0011-xcode-27-for-device-builds.md)).

1. Clone the repo and open `CreativityGym.xcodeproj` (the project's internal codename).
2. In **Signing & Capabilities**, for the `CreativityGym` and `CreativityGymWidgets` targets:
   - pick your team;
   - change the bundle identifier (`com.activeoutcome.create…`) to one of your own;
   - change the App Group (`group.com.activeoutcome.create`) to one of your own, in both targets.
3. Select the **Apple Vision Pro** simulator or your device, then Run.

Hand tracking, the stylus and the controllers only work on a real headset. See [docs/device-testing.md](docs/device-testing.md).

### Without a headset

The core logic and the renderer are Swift packages that build and test on any Mac:

```bash
cd Packages/PlumeCore && swift test -c release -Xswiftc -enable-testing
```

That runs all 537 core tests. Use the optimized (`-c release`) build: a few geometry tests replay whole castle and craft strokes and take minutes without optimization. `-enable-testing` keeps `@testable import` working.

Render a `.tilt` sketch offscreen on the Mac GPU with the same engine:

```bash
cd Packages/PlumeRender
swift run plume-render ../PlumeCore/Fixtures/TiltBrush/PerfTest/Light.tilt light.png
```

## Repository map

| Path | What |
|---|---|
| `CreativityGym/` | The visionOS app: studio, palette, editing, sketchbook, SharePlay, room, onboarding |
| `CreativityGymWidgets/` | Home-screen widgets |
| `CreativityGymTests/` | App unit tests |
| `Packages/PlumeCore` | Pure-Swift core: math, the `.tilt` format, brush catalog, stroke geometry, scene model, input logic. Unit tested. |
| `Packages/PlumeRender` | The Metal renderer (visionOS and macOS) and the `plume-render` offscreen CLI |
| `Resources/` | Brush textures, environments, starters and samples ([attribution](Resources/THIRD_PARTY_ASSETS.md), [sample credits](Resources/Samples/samples.json)) |
| `Tools/` | Python tools: `import_upstream.py` regenerates brush and environment data from a Tilt Brush checkout, plus doc and catalog generators |
| `docs/` | Engineering docs (see also [CONTRIBUTING](CONTRIBUTING.md)): [context](docs/CONTEXT.md), [architecture decisions](docs/adr/), [shader porting guide](docs/shader-porting-guide.md), [brush catalog](docs/06-brush-catalog.md), research and specs |

"Plume" was the engine's codename before the app was named Create, so you'll see it in package and type names.

## Contributing

Issues and pull requests are welcome, especially brush ports, shader fixes and device testing with the Muse stylus. Start with [docs/CONTEXT.md](docs/CONTEXT.md) (settled decisions and conventions) and [docs/shader-porting-guide.md](docs/shader-porting-guide.md).

Files ported from Tilt Brush keep Google's copyright line in their header. Please keep that line, and keep `NOTICE` and `Resources/THIRD_PARTY_ASSETS.md` up to date when you add ported code or assets.

## License

Code: Apache License 2.0. See [LICENSE](LICENSE) and [NOTICE](NOTICE). Portions are derived from Tilt Brush, Copyright 2020 Google LLC.

Sample sketches in `Resources/Samples` belong to their artists and are licensed CC BY 3.0. Credits and source links are in [samples.json](Resources/Samples/samples.json).
