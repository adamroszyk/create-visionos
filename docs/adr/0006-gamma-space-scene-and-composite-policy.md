# ADR 0006: Gamma-space scene, HDR bloom, explicit composite policy

- Status: Accepted; the mixed-immersion composite details depend on spike SPK-02
- Date: 2026-10-09

## Context
- Tilt Brush ran in Unity **Gamma** color space: vertex colors and textures are used raw, and lighting and blending happen on gamma values.
- It rendered to a half-float HDR target, ran Sonic Ether bloom, then **hard-clipped**, with no tonemapping. This produces the white cores with colored halos.
- The visionOS compositor expects **premultiplied, Display-P3, reverse-Z** content.
- In mixed immersion a pixel shows only if alpha > 0 and its depth is valid (WWDC24 10092). So additive strokes that write alpha 0 and no depth would disappear over passthrough.

## Decision
1. Render the scene in gamma space into `rgba16Float`, layered, foveated and MSAA. Sample textures as `unorm`, not `_srgb`.
2. Bloom works on the HDR target in rate-mapped (physical) space.
3. A final composite pass hard-clips, converts gamma to linear sRGB, then to Display P3, then premultiplies, and writes the drawable.
4. A **composite policy** for `.mixed`:
   - glow alpha = `k · luminance`, clamped;
   - glow depth = the nearest additive core depth, or the nearest opaque depth;
   - bloom intensity is attenuated, by default 0.5×.

   `.full` keeps Tilt Brush semantics: opaque sky, alpha 1.
5. Spike SPK-02 picks the default policy parameters on device.

## Consequences
- The look matches Tilt Brush in full immersion, and stays visible and plausible over passthrough.
- Every brush pipeline writes alpha and depth consistently with this policy (renderer spec).
