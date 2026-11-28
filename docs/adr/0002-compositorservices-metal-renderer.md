# ADR 0002: CompositorServices + Metal as the brush renderer

- Status: Accepted (user decision, 2026-10-09)

## Context
Brush rendering needs features RealityKit on visionOS lacks. See [research/02](../research/02-shaders-rendering.md) and [research/05](../research/05-platform-research.md).
- **Additive HDR blending with bloom.** Bloom drives the signature look of 23 % of the shipping brushes, and RealityKit on visionOS has no post-processing.
- **Custom vertex shaders.** Particle billboarding, curl-noise ribbons and multi-pass Toon outlines all need them. `CustomMaterial` is not available on visionOS.
- **Very large dynamic meshes.** Sketches run to millions of vertices.

CompositorServices gives full Metal in an `ImmersiveSpace`, with passthrough (`.mixed`, visionOS 2+) and progressive immersion (visionOS 26).

## Decision
- All painting and immersive viewing render with CompositorServices + Metal.
- RealityKit is reserved for an optional shared-space viewer (P2), which would reuse the same vertex buffers through `LowLevelMesh`.

## Consequences
- We render 100 % of the 70 shipping brushes faithfully, with bloom.
- **In-scene UI has to be our own Metal UI.** No RealityKit attachments are allowed in a CompositorServices space. SwiftUI windows can sit beside it. See ADR 0008.
- Spatial Personas do not appear in Metal spaces. That limits remote SharePlay; nearby SharePlay still works.
- Hover uses visionOS 26 tracking areas.
