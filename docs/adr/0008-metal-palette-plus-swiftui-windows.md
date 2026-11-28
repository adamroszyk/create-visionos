# ADR 0008: Small Metal palette in-scene and SwiftUI windows for everything else

- Status: Accepted
- Date: 2026-10-09

## Context
In a CompositorServices space, SwiftUI cannot be attached to hands or placed in the scene (ADR 0002). Tilt Brush's core UI is a panel ring on the non-dominant controller.

## Decision
- A **minimal Metal UI toolkit** for the hand palette (brushes, color, size, core tools, undo/redo), a radial quick menu and the gizmos.
  - Icons and labels are rasterized from SwiftUI via `ImageRenderer`.
  - Hover comes from tracking areas; interaction is gaze+pinch, fingertip poke, or the controller aim ray.
- **SwiftUI windows and ornaments** for the Sketchbook, Settings, environments, media import, export and help.
- **Every palette action is mirrored in a SwiftUI ornament.** This is the accessibility path: VoiceOver, Switch Control and Dwell work there.

## Consequences
- An estimated 4–6 engineer-weeks for the toolkit (the input/UI spec has the breakdown). Scope stays deliberately tiny.
