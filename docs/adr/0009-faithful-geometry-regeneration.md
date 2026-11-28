# ADR 0009: Regenerate stroke geometry exactly like Tilt Brush

- Status: Accepted
- Date: 2026-10-09

## Context
`.tilt` files store control points and a seed, never meshes. Tilt Brush regenerates every stroke on load. Its randomness comes from a stateless hash keyed by (seed, knot index or vertex index), so vertex counts must match for textures and scatter to match.

## Decision
- Port the brush classes line by line in `StrokeKit`: QuadStrip ×3 UV styles, Flat, Tube, Spray/LifetimeSpray, GeniusParticles, Hull, ConcaveHull.
- Use the Unity-semantics math shim and the bit-exact `StatelessRng`.
- `StrokeGenerator.regenerate` reproduces `PointerScript.RecreateLineFromMemory`.
- Drop the experimental classes nobody can create in the shipping app: ParentBrush family, Slice, Thick, Square, Tetra, BubbleWand. Unknown GUIDs render with a fallback brush and round-trip untouched.

## Consequences
- Old sketches look the same.
- Golden-mesh tests against Unity dumps are the acceptance gate (QA spec).
