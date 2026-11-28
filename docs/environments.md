# Environments (scenes): Dress Form, Pedestal and the other Tilt Brush stages

Tilt Brush ships 12 "environments": a stage, sky, lights, fog and dust that a sketch lives in. Two of them hold a prop you paint around: the **Dress Form** (a tailor's mannequin, for drawing outfits) and the **Pedestal** (a plinth for sculptures). This is how Plume shows them. Background: `docs/gap-analysis/09-environments-audio-tutorials-platform.md` (the upstream inventory and the ENV-xx gap rows) and `docs/specs/renderer-spec.md` section 6.

## What you see

| Immersion | Shows |
|---|---|
| **Full** | The whole scene: sky (gradient or panorama), stage, floor, backdrop, props, dust, snow or stars, fog, and the preset's two lights, which also light your strokes. |
| **Passthrough (mixed)** | Only the scene's **props**, standing in your real room: the Dress Form, the Pedestal, the Snowman, the Moon. Lit by a neutral room rig (below), with a soft contact shadow on your floor, no sky, no fog. Scenes without props (Standard, NightSky, the colour scenes) change nothing over passthrough, so a plain room is lit as before. |

The Studio window has a **Scene** section with the 12 environments in Tilt Brush's order. Choosing one is a single undo step, is saved in the sketch (`metadata.environmentPreset`), and is applied when a sketch opens. A new canvas returns to Standard. Switching in Full immersion fades through black (0.5 s out, 0.5 s in) like `SceneSettings.cs`; the lights, ambient and fog fade with it, so strokes darken and relight too.

**Where the props stand.** As in Tilt Brush, the room origin is on the floor and the props are 0.5 m along the room's +Z axis (the Dress Form faces the origin). With a blank canvas the origin is where the immersive space opened. **Place in front of me** (Studio, Scene section, space open) re-anchors the whole room: floor at the real floor, +Z along your facing direction, props 1.2 m ahead. Strokes already painted move with the room (`SketchPlacement.roomInFrontOfUser`).

## The scenes

| Scene | Full immersion | Over passthrough |
|---|---|---|
| **Standard** | Dusk gradient sky, black stage and ground, mountains, dust | nothing |
| **Night Sky** | Star and nebula panorama, stage, dust | nothing |
| **Space** | Milky Way panorama, six star systems around you, the moon (a 36 cm sphere at head height), the blue sun | the Moon floats in your room |
| **Dress Form** | Stage, concrete ground, mountains, dust, the dress form on its stand | the dress form on its stand, seated, with a floor shadow |
| **Pedestal** | Same stage with a fluted column | the column, with a floor shadow |
| **Snowman** | Pale snow sky, snowy hills, a 1.4 m snowman, falling snow | the snowman, with a floor shadow |
| **Pink Lemonade, Pistachio, Illustrative, Black** | Their gradient skies, fog, lights, dust | nothing |
| **White, Blue** | Their skies (Blue: its panorama), fog, lights | nothing |

## Passthrough, specifically

- **Neutral light.** The scenes' own colours are dusk purples and snow blues that would tint a prop in a real room. Over passthrough the props keep the scene's light *directions* but get a neutral warm key (strength 1.8, as DressForm's own), a dim cool fill, a dim neutral ambient and no fog (`EnvironmentRenderer.passthroughRig`).
- **Contact shadow.** Floor-standing props get a soft dark pool on your floor (`shadow` in the `.plumemesh`, computed from the prop's footprint by the importer; the floating moon gets none). It is premultiplied black, so it darkens the real floor without adding light, and it writes depth because the compositor drops pixels without valid depth even when they are translucent.
- **The floor.** Props stand on the *measured* floor (ARKit plane detection) or an eye-height estimate; see "The floor" below.

## Faithful to upstream, and where it is not

- **Seated torso.** Upstream's prefab raises the Dress Form's torso 33 cm above its pole (the FBX authors it seated, with the neck cap on top). Plume seats it (`NODE_ADJUST` in the importer), so the stand looks right in your room. Removing the entry restores upstream's floating torso.
- Shading is the glTF export shader (`EnvironmentDiffuse(LightMap)`, no specular), as the project asked (renderer-spec 6.1); in-app Unity used a specular shader with baked light, so the look is close but not identical. Normal maps (snow, moon) are not used.
- Snow and stars are stateless approximations of Unity's simulation: the fall is the terminal speed that gravity reaches against the Limit Velocity damping (about 2.2 dm/s), plus a gentle sway from the force module.

## What is not here yet

| Item | State |
|---|---|
| White and Blue grids | The `AmbientGrid` lattice of tiny crosses is not drawn. It is additive at about 6/255, which is nearly invisible against these skies upstream as well; both scenes keep their sky, fog and lights. |
| Sun flares (Space) | The three flare quads are positioned by `VRFlare.cs` relative to your head; not done. The sun itself is there. |
| Reflections, shadows on strokes | No reflection cube and no shadow maps. |
| Sky rotation | The panoramas use Unity's panorama convention; upstream's `_SkyboxRotation` (the scene pose) is not applied, so a world grab will not turn the sky. |
| The ground caps | `GroundDisk` is skipped (it only matters outside the environment bounds). |
| Lights, backdrop editing, reverb | Not done (ENV-20, ENV-21, ENV-23). |
| Headset | Everything above is verified on the Mac GPU, in the simulator and in tests; frames on the headset are not verified yet. |

## Content pipeline

`make import-upstream` (or `python3 -I Tools/import_content.py ../TiltBrush`) writes `Resources/Environments/`:

```
Resources/Environments/
  DressForm/dressform.plumemesh      one baked file per environment prefab
  Textures/*.png|jpg                 <= 1024 px, shared between environments
  Skies/*.jpg                        lat-long sky panoramas (2048 px; the Milky Way 4096 px)
  Icons/<Name>.png                   128 px picker icons
  THIRD_PARTY_ASSETS.md              every copied file and its upstream path (Apache-2.0)
```

The importer (`Tools/import_content.py`, with `Tools/fbx_reader.py`, a standard-library binary FBX reader) walks each `Assets/Resources/EnvironmentPrefabs/*.prefab`, bakes every active mesh into TB room space with the prefab transforms, reads the Unity `.mat` files and the dust `ParticleSystem`, and converts textures with `sips`. Rules worth knowing:

- Unity units per raw FBX unit = `globalScale x file unit scale x 0.01` (from the model's `.meta`). The Unity importer mirrors X, so positions use `-x` and the triangle order is reversed.
- `lod: low` objects (ground caps for a head outside the bounds) are skipped.
- `PROP_NODES` in the importer says which meshes are props (shown over passthrough). `EnvironmentController.passthroughProps` in the app mirrors it for the UI.
- `NODE_ADJUST` nudges one object (the torso); `SKIP_RENDERERS` leaves out objects only seen from below the ground and the script-placed flares. Unity's built-in sphere (moon, sun) is generated by the importer.
- `UNSUPPORTED` lists environments whose content would render wrongly (the two grid scenes); they ship no meshes. `NEVER_IMPORT` holds `Intro`, which carries the Tilt Brush logo (`docs/legal-and-licensing.md`).
- Particle systems become closed-form recipes (`box` or `sphere`/`sphereShell` emitters, random size and colour, fall and sway, spin). The dust emitter's box is rotated into world axes, because the prefab turns it by -90 degrees.
- ASCII FBX files (the snowman, the ground caps) are read by the same `fbx_reader.py` as the binary ones.
- A full import prunes output it no longer produces.

### `.plumemesh` (version 1, little endian)

```
"PLMS" | u32 1 | u32 jsonLength | u32 vertexCount | u32 indexCount | u32 0
json (UTF-8, space padded to a multiple of 16): name, bounds, submeshes[], particles[]
vertexCount x 44 bytes: f32 position[3], f32 normal[3], f32 uv0[2], f32 uv1[2], u8 color[4]
indexCount x u32
```

Positions and normals are in TB room space (Unity left-handed, 1 unit = 10 cm); triangles keep Unity's clockwise front faces; uv origin is bottom left. A submesh is an index range with a material (`diffuse`, `diffuseLightmap`, `black` or `emissive`, colour, base and lightmap textures, uv adjust), a `scope` (`prop` or `stage`) and a `lod`. Reader: `Packages/PlumeRender/Sources/PlumeRender/Environment/PlumeMesh.swift`.

## Renderer

- `Environment/EnvironmentRenderer.swift`: loads content off the render thread, owns the fade, hands the preset's light rig to the engine (`SceneLighting(environment:)`; it owns `RenderSettings.lighting` while an environment is shown) and encodes the sky, meshes and dust into the scene pass before the strokes.
- `Shaders/Environment.metal`: `vs_env`/`fs_env` (Disney diffuse with light 0, the SH-style light 1, ambient, optional baked-light multiply, exponential fog), `vs_env_sky` with `fs_env_sky` (LinearGradient) or `fs_env_sky_pano` (a lat-long panorama times tint times exposure, `Skybox.shader`), both on a cube around the eye drawn at depth 2e-4 (about 500 m, behind all geometry but well away from the far-plane clip) so the compositor keeps it, and `vs_env_dust`/`fs_env_dust` (stateless GPU dust bokeh, additive), `vs_env_particle`/`fs_env_particle` (snow and stars: legacy `Particles/Additive`, `2 x colour x tint x texture`, blended SrcAlpha One) and `vs_env_shadow`/`fs_env_shadow` (the contact shadow). A sky panorama that is missing or still loading shows the gradient.
- **The floor.** The room stands on the floor: ARKit plane detection gives it on the headset (`ARKitTracking.floorHeight`, log line `floor found at world y`); without it the height is estimated from the eyes (`EnvironmentFloor`: eyes 0.8 m or more above the world origin mean the origin is on the floor, otherwise the origin is at head height, as in the simulator, and the floor is a standing eye height below). The room is re-placed when the estimate moves, but only while nothing is painted.
- The engine hooks are `RenderCommand.setEnvironment(EnvironmentSelection?)`, two small calls in `RenderEngine.encode`, `SketchPlacement.roomInFrontOfUser` and the floor handling in `resolvePlacement`.

## Try it without a headset

```bash
cd Packages/PlumeRender
swift run plume-render --environment DressForm out.png --eye 0,1.5,1.2 --look 0,1.0,-0.5 --fov 60
swift run plume-render --environment DressForm props.png --mixed --checker   # props over a checkerboard
```

Tests: `swift test --filter EnvironmentTests` in `Packages/PlumeRender` (mesh format, both immersion modes, fade, lighting, placement, shader struct sizes) and `EnvironmentPickerTests` in `Packages/PlumeCore`.
