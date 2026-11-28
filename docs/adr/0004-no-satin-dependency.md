# ADR 0004: Do not depend on Satin; borrow its patterns

- Status: Accepted
- Date: 2026-10-09

## Context
The user suggested Satin, a Swift/Metal engine. The evaluation is in [research/06](../research/06-satin.md). Findings:
- The maintained line (Fabric-Project/Satin) does not compile for visionOS today.
- It uses the deprecated `tangents` projection.
- It lacks the visionOS 26 features we need: `queryDrawables`, tracking areas, progressive immersion, render quality.
- It allocates about 192 KiB of uniforms per mesh.
- It reallocates dynamic geometry on change.
- It compiles shaders at runtime, which causes first-use hitches.
- Its bus factor is about 1.

## Decision
- No package dependency.
- Borrow MIT-licensed patterns and snippets, with attribution in NOTICE:
  - the frame-loop ordering;
  - layered/dedicated branching with vertex amplification;
  - memoryless MSAA arrays;
  - the layered post-pass template;
  - tonemapping, Oklab and noise `.metal` snippets, after checking the provenance of each.

## Consequences
- We own about 3–5k lines of renderer core. In exchange the hot paths fit our data: append-only batch arenas and no per-object uniforms.
