# ADR 0001: Native Swift rewrite instead of a Unity port of Open Brush

- Status: Accepted
- Date: 2026-10-09

## Context
There are two ways to put Tilt Brush on Vision Pro:
- **(a) Port Open Brush**, the maintained Unity fork (Unity 6000.6 + URP), using Unity's visionOS "Metal" (CompositorServices) mode.
- **(b) Rewrite natively** in Swift, Metal and CompositorServices.

Evidence is in [research/05](../research/05-platform-research.md) §8.2.

**For Unity (a):**
- It is the fastest route to feature parity: brushes, tools, `.tilt` I/O, export and multiplayer already exist.

**Against Unity (a):**
- Unity Pro is required, about $2,310 per seat per year.
- Metal mode needs **HDR disabled for passthrough**, which conflicts with the HDR bloom look that a quarter of the brushes depend on.
- There are reports of 45 Hz locks and of bloom breaking under foveation.
- Native features would all need bridging: `GCStylus` pressure and haptics, tracking-area hover, SharePlay, `WorldAnchor`.
- Open Brush has no visionOS effort we could build on.

## Decision
Native rewrite (b).
- `.tilt`, the brush GUIDs and the shader semantics stay the compatibility contract.
- C# algorithms are ported line by line where fidelity matters: brush geometry, the RNG, the format.

## Consequences
- Large scope. It is contained by porting rather than redesigning, and by tiering the brushes (see the roadmap).
- Full control of the passthrough look, Muse-first input and Apple-native UX.
- No runtime licence cost and a small app size.
