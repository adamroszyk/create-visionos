# ADR 0003: Canvas space keeps Unity's axis convention

- Status: Accepted
- Date: 2026-10-09

## Context

Every `.tilt` sketch stores control points, scene/canvas transforms and widget poses in Unity's coordinate convention: left-handed, +X right, +Y up, +Z forward, with quaternions in (x, y, z, w). Tilt Brush has about 30 brush geometry classes that build vertices with cross products, `Quaternion.LookRotation`, `Vector3.right/up/forward`, and so on. All of that math assumes left-handed semantics.

visionOS (ARKit, RealityKit, CompositorServices) is right-handed: +X right, +Y up, **−Z forward**.

There are two ways to handle this:

1. **Convert at load time.** Mirror every control point into right-handed space and rewrite every geometry algorithm so its cross products and winding come out mirrored correctly.
2. **Keep canvas space in Unity's convention.** Port the geometry code almost line by line, and convert to visionOS space once, with a single reflection matrix at the canvas root in the renderer.

## Decision

Option 2.

- `PlumeCore` (TiltFormat, StrokeKit, SketchModel) uses Unity semantics for all canvas-space math. `PlumeMath` provides Unity-compatible helpers (`Quat.lookRotation`, `Quat.euler`, `Vec3.unityNormalized`, `Mathf.*`) and a bit-exact `StatelessRng`.
- The change of basis Unity → visionOS is `S = diag(1, 1, −1)` (`AxisConvention.unityToRealityKit`).
- Each frame the renderer builds `world_from_canvas = world_from_scene(RH) · S · canvas_from_strokes(LH)`.
  - Input poses from ARKit (right-handed world space) go back to canvas space through the inverse, which is also where `S` gets applied: `canvas_from_world = S · (world_from_scene)⁻¹`.
- `S` has determinant −1, so it mirrors *object-space* winding. **Screen-space** winding does not change, though: `S` maps every canvas point to the same physical location Unity rendered it at, so the projected triangle has the same orientation on screen as in Tilt Brush.
  - Brush pipelines that cull faces therefore keep Unity's convention: clockwise front faces as seen by the viewer, `MTLWinding.clockwise`.
  - This is centralized in `BrushPipelineFactory.frontFacing(for:)`.
  - It is verified by the golden-image test `RND-22`: a single-sided brush seen from the front and from behind. That test also settles the Metal viewport y-flip.
- Normals transform with the inverse-transpose of the full `world_from_canvas`, which includes `S`. Tangent handedness (`w`) is negated by `S`; the shared shader header handles that.
- *Revision 2026-10-09: an earlier draft said to invert the winding. The renderer spec (§2) showed why that is wrong.*

## Consequences

- Geometry ports can be checked line by line against the C# source, and the `.tilt` load/save path is lossless: no float round-trip through a reflection.
- Developers have to keep the spaces straight. Names say which space a value lives in (`canvasPos`, `worldPos`, `scenePose`), and `SketchModel` APIs only take canvas-space values.
- Exporters (USDZ/glTF) apply the same `S` (USD forward is −Z), exactly as Tilt Brush's own USD exporter did with `AxisConvention.kUsd`.
